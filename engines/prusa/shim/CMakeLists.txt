# SPDX-License-Identifier: AGPL-3.0-only
#
# PrusaEngineCore: PrusaSlicer's slicing core plus SlicerKit's ABI shim, as one dynamic library
# that exports only sk_prusa_engine (SK-22).
#
# The shim's C++ and the ABI it implements are portable; only the packaging is per platform.
# Apple platforms get a framework (below).
#
# It links the PrusaCore package (libslic3r, the profile reader and their dependencies, installed
# by the fork named in engine.lock.json), so the shim compiles with the core's exact settings.
# scripts/build-engine.sh drives it; by hand, for the Mac:
#
#   cmake -S engines/prusa/shim -B <build> -G Ninja -DCMAKE_BUILD_TYPE=Release \
#         -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
#         -DCMAKE_PREFIX_PATH=<PrusaCore package>
#   cmake --build <build>
cmake_minimum_required(VERSION 3.24)
project(PrusaEngineCore LANGUAGES C CXX)

find_package(PrusaCore CONFIG REQUIRED)

# Version and provenance, from the lock file, for info_json.
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/../engine.lock.json" _lock)
string(JSON SK_PRUSA_TAG GET "${_lock}" upstream tag)
string(JSON SK_PRUSA_COMMIT GET "${_lock}" upstream commit)
string(JSON SK_PRUSA_REVISION GET "${_lock}" binary revision)

if (NOT APPLE)
    message(FATAL_ERROR "Packaging the engine for ${CMAKE_SYSTEM_NAME} isn't written yet; the shim itself is portable.")
endif ()

set(_sources
    engine.cpp
    job.cpp
    picture.cpp
    picture.hpp
    profiles.cpp
    selection.cpp
    selection.hpp
    settings.cpp
    shim.hpp
    include/sk_prusa_engine.h
)

# What the framework and the tests' program compile alike.
function(add_shim _target)
    target_include_directories(${_target} PRIVATE
        include
        "${CMAKE_CURRENT_SOURCE_DIR}/../../../abi"
    )
    target_compile_definitions(${_target} PRIVATE
        SK_PRUSA_TAG="${SK_PRUSA_TAG}"
        SK_PRUSA_COMMIT="${SK_PRUSA_COMMIT}"
        SK_PRUSA_REVISION=${SK_PRUSA_REVISION}
    )
    target_link_libraries(${_target} PRIVATE PrusaCore::libslic3r PrusaCore::prusa_core_profiles
        PrusaCore::fastfloat)
    set_target_properties(${_target} PROPERTIES
        CXX_STANDARD 20
        CXX_STANDARD_REQUIRED ON
        CXX_VISIBILITY_PRESET hidden
        VISIBILITY_INLINES_HIDDEN ON
    )
endfunction()

# The shim's own tests, one process per case (scripts/test-shim.sh). SK_PRUSA_SANITIZE is
# "address" or "thread": it sees the shim, not the prebuilt core.
option(SK_PRUSA_TESTS "Build the shim's tests instead of the framework" OFF)
if (SK_PRUSA_TESTS)
    set(SK_PRUSA_SANITIZE "" CACHE STRING "A sanitizer for the tests: address or thread")
    enable_testing()
    add_executable(shim_tests tests/shim_tests.cpp ${_sources})
    add_shim(shim_tests)
    target_link_options(shim_tests PRIVATE "LINKER:-no_warn_duplicate_libraries")
    if (SK_PRUSA_SANITIZE)
        target_compile_options(shim_tests PRIVATE -fsanitize=${SK_PRUSA_SANITIZE} -g -fno-omit-frame-pointer)
        target_link_options(shim_tests PRIVATE -fsanitize=${SK_PRUSA_SANITIZE})
    endif ()
    foreach (_case IN ITEMS check-in-calling-thread check-in-parallel-for check-in-task-group check-in-pipeline
                            check-in-slice slice-without-a-preview reports-while-writing side-by-side
                            profiles-on-one-thread unreadable-profiles
                            settings-round-trip out-of-memory check-finds-missing-profiles
                            cancelled-while-waiting estimate-in-any-locale estimate-of-an-extreme-scale
                            estimate-of-many-holes estimate-of-a-million-triangles
                            check-while-listing check-after-listing fuzzy-skin-without-a-step)
        add_test(NAME ${_case} COMMAND shim_tests ${_case} "${PrusaCore_DATA_DIR}")
        set_tests_properties(${_case} PROPERTIES TIMEOUT 300)
    endforeach ()
    return()
endif ()

add_library(PrusaEngineCore SHARED ${_sources})
add_shim(PrusaEngineCore)

# Some of the core's headers put their own path into the code. It starts at the package's folder, so
# that the engine doesn't name the folders of the Mac that built it.
cmake_path(GET PrusaCore_DATA_DIR PARENT_PATH _share)
cmake_path(GET _share PARENT_PATH _package)
target_compile_options(PrusaEngineCore PRIVATE "-ffile-prefix-map=${_package}/=")

# Only the entry point is visible, so several engines (two libslic3r forks with the same C++
# symbols) can live in one app.
target_link_options(PrusaEngineCore PRIVATE
    "LINKER:-exported_symbol,_sk_prusa_engine"
    "LINKER:-dead_strip"
    "LINKER:-dead_strip_dylibs"
    # CMake repeats static libraries on the link line to satisfy their order; harmless.
    "LINKER:-no_warn_duplicate_libraries"
)

string(REGEX REPLACE "^version_" "" _version "${SK_PRUSA_TAG}")
# A bundle's version has numbers only; info_json has the whole one.
string(REGEX REPLACE "-.*$" "" _bundle_version "${_version}")
set_target_properties(PrusaEngineCore PROPERTIES
    FRAMEWORK ON
    PUBLIC_HEADER include/sk_prusa_engine.h
    MACOSX_FRAMEWORK_IDENTIFIER io.github.h3ckman.slicerkit.PrusaEngineCore
    MACOSX_FRAMEWORK_SHORT_VERSION_STRING "${_bundle_version}"
    MACOSX_FRAMEWORK_BUNDLE_VERSION "${SK_PRUSA_REVISION}"
    INSTALL_NAME_DIR "@rpath"
    BUILD_WITH_INSTALL_NAME_DIR ON
)

# Ship the binary without its local symbols and keep them in a dSYM beside the framework, so apps
# are smaller and crash reports still symbolicate (package-xcframework.sh puts the dSYM in the
# XCFramework). Runs after every link, so the dSYM always comes from the binary before it's
# stripped. dsymutil writes the binary's path into the dSYM as it's given, so it gets a relative one.
add_custom_command(TARGET PrusaEngineCore POST_BUILD
    COMMAND xcrun dsymutil "$<PATH:RELATIVE_PATH,$<TARGET_FILE:PrusaEngineCore>,${CMAKE_BINARY_DIR}>"
            -o PrusaEngineCore.framework.dSYM
    COMMAND xcrun strip -x "$<TARGET_FILE:PrusaEngineCore>"
    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}"
    VERBATIM
)

# A framework for the Mac keeps its files in Versions/A, its resources in a folder of their own
# there, and links to them at its top. One for iOS is flat.
set(_bundle "$<TARGET_BUNDLE_DIR:PrusaEngineCore>")
set(_content "$<TARGET_FILE_DIR:PrusaEngineCore>")
set(_resources "${_content}")
set(_link_modules "")
if (NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
    set(_resources "${_content}/Resources")
    set(_link_modules COMMAND ${CMAKE_COMMAND} -E create_symlink "Versions/Current/Modules" "${_bundle}/Modules")
endif ()

# A module map, so Swift can import the entry point (`import PrusaEngineCore`).
add_custom_command(TARGET PrusaEngineCore POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "${_content}/Modules"
    COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/include/module.modulemap" "${_content}/Modules/module.modulemap"
    ${_link_modules}
    VERBATIM
)

# PrusaCore's package has the license of PrusaSlicer, of every dependency and of the code inside
# their sources; NOTICE.md says what's where. The profiles are the only data the core reads.
foreach (_folder IN ITEMS "${_share}/licenses" "${PrusaCore_DATA_DIR}/presets")
    if (NOT IS_DIRECTORY "${_folder}")
        message(FATAL_ERROR "PrusaCore's package has no ${_folder}: use the release engine.lock.json names.")
    endif ()
endforeach ()
add_custom_command(TARGET PrusaEngineCore POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E rm -rf "${_resources}/Licenses" "${_resources}/PrusaResources"
    COMMAND ${CMAKE_COMMAND} -E copy_directory "${_share}/licenses" "${_resources}/Licenses"
    COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/../NOTICE.md" "${CMAKE_CURRENT_SOURCE_DIR}/../LICENSE" "${_resources}/"
    COMMAND ${CMAKE_COMMAND} -E copy_directory "${PrusaCore_DATA_DIR}/presets" "${_resources}/PrusaResources/presets"
    VERBATIM
)

# A Mac loads only signed code, and stripping broke the linker's signature. An app signs the
# framework again with its own identity.
if (NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
    add_custom_command(TARGET PrusaEngineCore POST_BUILD
        COMMAND xcrun codesign --force --sign - "${_bundle}"
        VERBATIM
    )
endif ()
