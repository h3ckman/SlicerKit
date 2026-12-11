# SPDX-License-Identifier: AGPL-3.0-only
#
# OrcaEngineCore: OrcaSlicer's slicing core plus SlicerKit's ABI shim, as one dynamic library
# that exports only sk_orca_engine (SK-22).
#
# The shim's C++ and the ABI it implements are portable; only the packaging is per platform.
# Apple platforms get a framework (below); other platforms (Android's .so, a WebAssembly
# module) add their packaging in the same place when they come, on the OrcaCore package the
# fork publishes for them.
#
# It links the OrcaCore package (libslic3r and its dependencies, installed by the fork named
# in engine.lock.json, SK-21), so the shim compiles with libslic3r's exact settings and links
# everything libslic3r links. scripts/build-engine.sh drives it; by hand, per slice:
#
#   cmake -S engines/orca/shim -B <build> -G Ninja -DCMAKE_SYSTEM_NAME=iOS \
#         -DCMAKE_OSX_SYSROOT=iphonesimulator -DCMAKE_OSX_ARCHITECTURES=arm64 \
#         -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_PREFIX_PATH=<Orca core prefix>
#   cmake --build <build>
cmake_minimum_required(VERSION 3.24)
project(OrcaEngineCore LANGUAGES C CXX)

# The vendor bundles the framework carries (OrcaFilamentLibrary is always added: other
# vendors' filaments inherit from it).
set(SK_BUNDLED_VENDORS "Creality" CACHE STRING "Profile vendors to bundle")

find_package(OrcaCore CONFIG REQUIRED)

# Version and provenance, from the lock file, for info_json.
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/../engine.lock.json" _lock)
string(JSON SK_ORCA_TAG GET "${_lock}" upstream tag)
string(JSON SK_ORCA_COMMIT GET "${_lock}" upstream commit)
string(JSON SK_ORCA_REVISION GET "${_lock}" binary revision)

add_library(OrcaEngineCore SHARED
    engine.cpp
    job.cpp
    profiles.cpp
    settings.cpp
    thumbnails.cpp
    shim.hpp
    include/sk_orca_engine.h
)
target_include_directories(OrcaEngineCore PRIVATE
    include
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../abi"
)
target_compile_definitions(OrcaEngineCore PRIVATE
    SK_ORCA_TAG="${SK_ORCA_TAG}"
    SK_ORCA_COMMIT="${SK_ORCA_COMMIT}"
    SK_ORCA_REVISION=${SK_ORCA_REVISION}
)
target_link_libraries(OrcaEngineCore PRIVATE OrcaCore::libslic3r)
set_target_properties(OrcaEngineCore PROPERTIES
    CXX_STANDARD 17
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
)
if (NOT APPLE)
    message(FATAL_ERROR "Packaging the engine for ${CMAKE_SYSTEM_NAME} isn't written yet; the shim itself is portable.")
endif ()

# Apple: a framework. Only the entry point is visible, so several engines (two libslic3r
# forks with the same C++ symbols) can live in one app.
target_link_options(OrcaEngineCore PRIVATE
    "LINKER:-exported_symbol,_sk_orca_engine"
    "LINKER:-dead_strip"
    # Drop system frameworks nothing calls: OpenCV and OCCT's visualization toolkits ask
    # for UIKit and IOKit (private on iOS) on behalf of code the engine never uses.
    "LINKER:-dead_strip_dylibs"
    # CMake repeats static libraries on the link line to satisfy their order; harmless.
    "LINKER:-no_warn_duplicate_libraries"
)

string(REGEX REPLACE "^v" "" _version "${SK_ORCA_TAG}")
set_target_properties(OrcaEngineCore PROPERTIES
    FRAMEWORK ON
    PUBLIC_HEADER include/sk_orca_engine.h
    MACOSX_FRAMEWORK_IDENTIFIER io.github.h3ckman.slicerkit.OrcaEngineCore
    MACOSX_FRAMEWORK_SHORT_VERSION_STRING "${_version}"
    MACOSX_FRAMEWORK_BUNDLE_VERSION "${SK_ORCA_REVISION}"
    INSTALL_NAME_DIR "@rpath"
    BUILD_WITH_INSTALL_NAME_DIR ON
    XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED NO
)
# Ship the binary without its local symbols (about a quarter of its size) and keep them in a
# dSYM beside the framework, so apps are smaller and crash reports still symbolicate
# (package-xcframework.sh puts the dSYM in the XCFramework). Runs after every link, so the
# dSYM always comes from the binary before it's stripped.
add_custom_command(TARGET OrcaEngineCore POST_BUILD
    COMMAND xcrun dsymutil "$<TARGET_FILE:OrcaEngineCore>" -o "${CMAKE_BINARY_DIR}/OrcaEngineCore.framework.dSYM"
    COMMAND xcrun strip -x "$<TARGET_FILE:OrcaEngineCore>"
    VERBATIM
)
# A module map, so Swift can import the entry point (`import OrcaEngineCore`).
add_custom_command(TARGET OrcaEngineCore POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>/Modules"
    COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/include/module.modulemap"
            "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>/Modules/module.modulemap"
    VERBATIM
)
# The data files libslic3r reads while slicing and the bundled profiles, from the OrcaCore
# package, inside the framework: the engine and its data ship as one artifact.
set(_resources "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>/OrcaResources")
set(_copy_vendors "")
foreach (_vendor IN LISTS SK_BUNDLED_VENDORS ITEMS OrcaFilamentLibrary)
    list(APPEND _copy_vendors
        COMMAND ${CMAKE_COMMAND} -E copy "${OrcaCore_DATA_DIR}/profiles/${_vendor}.json" "${_resources}/profiles/"
        COMMAND ${CMAKE_COMMAND} -E copy_directory "${OrcaCore_DATA_DIR}/profiles/${_vendor}" "${_resources}/profiles/${_vendor}")
endforeach ()
# The licences: OrcaSlicer's and every dependency's from the OrcaCore package, the notices of
# libraries that keep their licence in their sources (../licenses), and NOTICE.md mapping them.
cmake_path(GET OrcaCore_DATA_DIR PARENT_PATH _orca_share)
if (NOT EXISTS "${_orca_share}/licenses")
    message(FATAL_ERROR "The Orca core has no licences (${_orca_share}/licenses): use a published "
                        "OrcaCore release, or rebuild it with OrcaCore's build_core.sh.")
endif ()
set(_bundle "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>")
add_custom_command(TARGET OrcaEngineCore POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E rm -rf "${_bundle}/Licenses"
    COMMAND ${CMAKE_COMMAND} -E copy_directory "${_orca_share}/licenses" "${_bundle}/Licenses"
    COMMAND ${CMAKE_COMMAND} -E copy "${OrcaCore_DATA_DIR}/LICENSE.txt" "${_bundle}/Licenses/OrcaSlicer/LICENSE.txt"
    COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_CURRENT_SOURCE_DIR}/../licenses" "${_bundle}/Licenses/source-notices"
    COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/../NOTICE.md" "${CMAKE_CURRENT_SOURCE_DIR}/../LICENSE" "${_bundle}/"
    VERBATIM
)
add_custom_command(TARGET OrcaEngineCore POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E rm -rf "${_resources}"
    COMMAND ${CMAKE_COMMAND} -E make_directory "${_resources}/profiles"
    COMMAND ${CMAKE_COMMAND} -E copy_directory "${OrcaCore_DATA_DIR}/info" "${_resources}/info"
    COMMAND ${CMAKE_COMMAND} -E copy_directory "${OrcaCore_DATA_DIR}/flush" "${_resources}/flush"
    ${_copy_vendors}
    VERBATIM
)
