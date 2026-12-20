cmake_minimum_required(VERSION 3.22.1)

project(gltf VERSION 0.14.0)

include(CTest)

configure_file(src/gltf_config.h.in gltf_config.h)

set(CMAKE_CXX_STANDARD 20)

option(GLTF_BUILD_TEST  "Enable building tests"            OFF)
option(GLTF_BUILD_FUZZ  "Enable building libFuzzer targets" OFF)

# WebAssembly SIMD (-msimd128), on by default: every browser with WebGPU has
# it. Compiles this directory with it (the library and the third-party code it
# builds); the target passes it on to its consumers below.
option(GLTF_WASM_SIMD "WebAssembly builds: use SIMD (-msimd128)" ON)
if(EMSCRIPTEN AND GLTF_WASM_SIMD)
    add_compile_options(-msimd128)
    add_link_options(-msimd128)
endif()

# Floating-point precision used throughout the public API.
# Must match between the library build and any consumer that includes the headers.
set(GLTF_REAL_NUMBER_TYPE "double" CACHE STRING "Floating-point type used in the public API (float or double)")

message(STATUS ${PROJECT_NAME})

include(dependencies/vector_math.cmake)
set(DRACO_BUILD_ENCODER OFF)
include(dependencies/draco.cmake)
include(dependencies/meshoptimizer.cmake)

# Shared (a library file next to the app) or static (linked into the app).
# Shared by default on Android, macOS, iOS, Windows and Linux; an app that
# links every library into its one binary sets GLTF_SHARED OFF, together with
# the libraries that use gltf (campello_renderer's CAMPELLO_RENDERER_SHARED).
# Web: always static, linked into the app's own .wasm. A SHARED library there
# is a side module the page must fetch and load at runtime (emsdk 7 builds
# one; older releases quietly built a static library).
option(GLTF_SHARED "Build gltf as a shared library (OFF: static)" ON)
if(EMSCRIPTEN OR NOT GLTF_SHARED)
    set(_gltf_library_type STATIC)
else()
    set(_gltf_library_type SHARED)
endif()

add_library(${PROJECT_NAME} ${_gltf_library_type}
    src/gltf.cpp src/base64.cpp src/utils.cpp src/writer.cpp src/khr_interactivity.cpp src/khr_interactivity_ops.cpp src/khr_interactivity_runtime.cpp
)
set_target_properties(${PROJECT_NAME} PROPERTIES
    WINDOWS_EXPORT_ALL_SYMBOLS ON
    UNITY_BUILD ON
)
target_link_libraries(${PROJECT_NAME} PUBLIC
    vector_math::vector_math
PRIVATE
    draco_static
    meshoptimizer
)
target_compile_definitions(${PROJECT_NAME} PUBLIC
    GLTF_REAL_NUMBER_TYPE=${GLTF_REAL_NUMBER_TYPE}
    $<$<PLATFORM_ID:Windows>:_USE_MATH_DEFINES>
)

include(GNUInstallDirs)
include(CMakePackageConfigHelpers)

target_include_directories(gltf PUBLIC
    "$<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/inc>"
    "$<BUILD_INTERFACE:${PROJECT_BINARY_DIR}>"
    "$<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>"
)

# Consumers compile and link with SIMD too (the link tells wasm-opt to accept it).
if(EMSCRIPTEN AND GLTF_WASM_SIMD)
    target_compile_options(gltf INTERFACE -msimd128)
    target_link_options(gltf INTERFACE -msimd128)
endif()

# The library reports a file's errors by throwing (std::invalid_argument, the
# JSON parser's errors), and KHR_interactivity validation throws and catches
# internally to reject a graph. Emscripten builds have exception catching off
# by default, so those throws aborted the thread instead (a model with an
# invalid interactivity graph didn't open at all). GLTF_WASM_EXCEPTIONS (on)
# compiles the library with catching and links its consumers with it. It uses
# Emscripten's JavaScript-based exceptions (-fexceptions), which work with
# ASYNCIFY, unlike -fwasm-exceptions. Consumers that catch the library's
# exceptions compile that code with -fexceptions too.
option(GLTF_WASM_EXCEPTIONS "WebAssembly builds: catch exceptions (-fexceptions)" ON)
if(EMSCRIPTEN AND GLTF_WASM_EXCEPTIONS)
    target_compile_options(gltf PRIVATE -fexceptions)
    target_link_options(gltf INTERFACE -fexceptions)
endif()

# ── Install ────────────────────────────────────────────────────────────────

install(TARGETS gltf
    EXPORT gltfTargets
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
    INCLUDES DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
)

# Public headers
install(DIRECTORY inc/
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
    FILES_MATCHING PATTERN "*.hpp" PATTERN "*.h"
)

# Generated version header
install(FILES "${PROJECT_BINARY_DIR}/gltf_config.h"
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
)

# CMake package config files
install(EXPORT gltfTargets
    FILE gltfTargets.cmake
    NAMESPACE gltf::
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/gltf
)

configure_package_config_file(
    "${CMAKE_CURRENT_SOURCE_DIR}/cmake/gltfConfig.cmake.in"
    "${CMAKE_CURRENT_BINARY_DIR}/gltfConfig.cmake"
    INSTALL_DESTINATION "${CMAKE_INSTALL_LIBDIR}/cmake/gltf"
)
add_library(gltf::gltf ALIAS gltf)

write_basic_package_version_file(
    "${CMAKE_CURRENT_BINARY_DIR}/gltfConfigVersion.cmake"
    VERSION ${PROJECT_VERSION}
    # 0.x: a minor release may break the API, so only the same minor matches.
    COMPATIBILITY SameMinorVersion
)

install(FILES
    "${CMAKE_CURRENT_BINARY_DIR}/gltfConfig.cmake"
    "${CMAKE_CURRENT_BINARY_DIR}/gltfConfigVersion.cmake"
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/gltf
)

if (GLTF_BUILD_FUZZ)
    # Coverage instrumentation (-fsanitize=fuzzer-no-link) still requires
    # clang. The fuzzer ENGINE runtime is compiled from source (no pre-install).
    # The flag injects weak references to sanitizer coverage symbols that are
    # only resolved when the runtime is linked, so we check compilation only.
    include(CheckCXXCompilerFlag)
    set(_SAVED_TRY_COMPILE_TARGET_TYPE ${CMAKE_TRY_COMPILE_TARGET_TYPE})
    set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
    check_cxx_compiler_flag("-fsanitize=fuzzer-no-link" COMPILER_SUPPORTS_FUZZER_NO_LINK)
    set(CMAKE_TRY_COMPILE_TARGET_TYPE ${_SAVED_TRY_COMPILE_TARGET_TYPE})
    unset(_SAVED_TRY_COMPILE_TARGET_TYPE)
    if (NOT COMPILER_SUPPORTS_FUZZER_NO_LINK)
        message(FATAL_ERROR
            "GLTF_BUILD_FUZZ requires a clang compiler that supports "
            "-fsanitize=fuzzer-no-link (coverage instrumentation). "
            "Use clang/clang++. The fuzzer runtime is built from source automatically.")
    endif()

    # Fetch and build the libFuzzer runtime from LLVM compiler-rt sources.
    include(dependencies/libfuzzer.cmake)

    # -fsanitize=fuzzer-no-link  → instrument code for coverage (no runtime linked)
    # -fsanitize=address         → AddressSanitizer for memory error detection
    set(FUZZ_COMPILE_FLAGS "-fsanitize=fuzzer-no-link,address" "-fno-omit-frame-pointer" "-g" "-O1")
    set(FUZZ_LINK_FLAGS    "-fsanitize=address")

    foreach(TARGET fuzz_gltf fuzz_glb)
        add_executable(${PROJECT_NAME}_${TARGET} fuzz/${TARGET}.cpp)
        target_link_libraries(${PROJECT_NAME}_${TARGET} ${PROJECT_NAME} fuzzer_runtime)
        target_compile_options(${PROJECT_NAME}_${TARGET} PRIVATE ${FUZZ_COMPILE_FLAGS})
        target_link_options(${PROJECT_NAME}_${TARGET}    PRIVATE ${FUZZ_LINK_FLAGS})
    endforeach()

    # Copy seed corpus next to the binaries so fuzz targets can be run directly.
    file(COPY fuzz/corpus DESTINATION ${CMAKE_BINARY_DIR})
    message(STATUS "libFuzzer targets: ${PROJECT_NAME}_fuzz_gltf, ${PROJECT_NAME}_fuzz_glb")
    message(STATUS "Seed corpus copied to: ${CMAKE_BINARY_DIR}/corpus/")
endif()

if (GLTF_BUILD_TEST)
    # googletest
    SET(BUILD_GMOCK OFF CACHE BOOL "DISABLE GMOCK")
    SET(INSTALL_GTEST OFF CACHE BOOL "DISABLE INSTALL_GTEST")
    include(dependencies/googletest.cmake)

    add_executable(${PROJECT_NAME}_test
        test/main.cpp
        test/materials.cpp
        test/extensions.cpp
        test/validation.cpp
        test/gltf21.cpp
        test/interactivity_conformance.cpp
        test/interactivity_runtime.cpp
        test/writer.cpp
    )
    set_target_properties(${PROJECT_NAME}_test PROPERTIES UNITY_BUILD ON)
    # Compiled on its own: checks that gltf/writer.hpp is self-contained.
    set_source_files_properties(test/writer.cpp PROPERTIES SKIP_UNITY_BUILD_INCLUSION ON)
    target_link_libraries(${PROJECT_NAME}_test
        ${PROJECT_NAME}
        gtest
        meshoptimizer
    )
    add_test(NAME gltf_test COMMAND ${PROJECT_NAME}_test)
    list(APPEND CMAKE_CTEST_ARGUMENTS "--output-on-failure")
endif()
