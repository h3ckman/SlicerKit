# SPDX-License-Identifier: AGPL-3.0-only
#
# OrcaEngineCore: OrcaSlicer's slicing core plus SlicerKit's ABI shim, as one dynamic
# framework per Apple platform slice that exports only sk_orca_engine (SK-22).
#
# Orca's own build is included from the fork named in engine.lock.json (SK-21), so the
# shim compiles with libslic3r's exact settings and links everything libslic3r links.
# scripts/build-engine.sh drives it; by hand, per slice:
#
#   cmake -S engines/orca/shim -B <build> -G Ninja -DCMAKE_SYSTEM_NAME=iOS \
#         -DCMAKE_OSX_SYSROOT=iphonesimulator -DCMAKE_OSX_ARCHITECTURES=arm64 \
#         -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DORCA_SOURCE=<fork checkout> \
#         -DCMAKE_PREFIX_PATH=<the fork's dependency prefix for this slice>
#   cmake --build <build> --target OrcaEngineCore
cmake_minimum_required(VERSION 3.24)
project(OrcaEngineCore LANGUAGES C CXX)

set(ORCA_SOURCE "" CACHE PATH "Checkout of the OrcaSlicer fork named in engine.lock.json")
set(SK_RESOURCES_DIR "" CACHE PATH "Profiles and data files to bundle in the framework (scripts/export-profiles.sh)")
if (NOT EXISTS "${ORCA_SOURCE}/src/libslic3r/CMakeLists.txt")
    message(FATAL_ERROR "ORCA_SOURCE must point at a checkout of the OrcaSlicer fork (got '${ORCA_SOURCE}')")
endif ()

# Version and provenance, from the lock file, for info_json.
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/../engine.lock.json" _lock)
string(JSON SK_ORCA_TAG GET "${_lock}" upstream tag)
string(JSON SK_ORCA_COMMIT GET "${_lock}" upstream commit)
string(JSON SK_ORCA_REVISION GET "${_lock}" binary revision)

# Orca's slicing core alone: no GUI, Design tab, tests or precompiled headers.
set(ORCA_CORE_ONLY ON CACHE BOOL "" FORCE)
set(SLIC3R_CAD OFF CACHE BOOL "" FORCE)
set(SLIC3R_PCH OFF CACHE BOOL "" FORCE)
set(BUILD_TESTS OFF CACHE BOOL "" FORCE)
add_subdirectory("${ORCA_SOURCE}" orca EXCLUDE_FROM_ALL)

add_library(OrcaEngineCore SHARED
    engine.cpp
    job.cpp
    profiles.cpp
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
target_link_libraries(OrcaEngineCore PRIVATE libslic3r)
# Orca also sets include paths, defines (SLIC3R_CAD among them, which changes what its
# headers declare) and options for whole directories rather than on the libslic3r target.
# Take them from libslic3r's directory, so the shim sees Orca's headers exactly as
# libslic3r was compiled.
foreach (_property INCLUDE_DIRECTORIES COMPILE_DEFINITIONS COMPILE_OPTIONS)
    get_property(_orca_${_property} DIRECTORY "${ORCA_SOURCE}/src/libslic3r" PROPERTY ${_property})
endforeach ()
target_include_directories(OrcaEngineCore SYSTEM PRIVATE ${_orca_INCLUDE_DIRECTORIES})
target_compile_definitions(OrcaEngineCore PRIVATE ${_orca_COMPILE_DEFINITIONS})
target_compile_options(OrcaEngineCore PRIVATE ${_orca_COMPILE_OPTIONS})
# Only the entry point is visible, so several engines (two libslic3r forks with the same
# C++ symbols) can live in one app.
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
    CXX_STANDARD 17
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
    FRAMEWORK ON
    PUBLIC_HEADER include/sk_orca_engine.h
    MACOSX_FRAMEWORK_IDENTIFIER io.github.h3ckman.slicerkit.OrcaEngineCore
    MACOSX_FRAMEWORK_SHORT_VERSION_STRING "${_version}"
    MACOSX_FRAMEWORK_BUNDLE_VERSION "${SK_ORCA_REVISION}"
    INSTALL_NAME_DIR "@rpath"
    BUILD_WITH_INSTALL_NAME_DIR ON
    XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED NO
)
# A module map, so Swift can import the entry point (`import OrcaEngineCore`).
add_custom_command(TARGET OrcaEngineCore POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>/Modules"
    COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/include/module.modulemap"
            "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>/Modules/module.modulemap"
    VERBATIM
)
# The bundled profiles and the data files libslic3r reads while slicing, inside the
# framework, so the engine and its data ship as one artifact.
if (SK_RESOURCES_DIR)
    add_custom_command(TARGET OrcaEngineCore POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E rm -rf "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>/OrcaResources"
        COMMAND ${CMAKE_COMMAND} -E copy_directory "${SK_RESOURCES_DIR}"
                "$<TARGET_BUNDLE_CONTENT_DIR:OrcaEngineCore>/OrcaResources"
        VERBATIM
    )
endif ()
