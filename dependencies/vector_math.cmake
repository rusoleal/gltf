cmake_minimum_required(VERSION 3.5.0 FATAL_ERROR)

set(CMAKE_POLICY_DEFAULT_CMP0077 NEW)

# Skip if vector_math target is already defined (e.g., by parent project)
set(GLTF_VECTOR_MATH_VERSION 0.7.0)  # with its next minor (0.8) below and in cmake/gltfConfig.cmake.in

# Afterwards vector_math::vector_math exists, whichever way it came.
macro(_gltf_vector_math_alias)
    if(NOT TARGET vector_math::vector_math AND TARGET vector_math)
        add_library(vector_math::vector_math ALIAS vector_math)
    endif()
endmacro()

if(TARGET vector_math OR TARGET vector_math::vector_math)
    message(STATUS "vector_math target already exists, skipping FetchContent")
    _gltf_vector_math_alias()
    return()
endif()

# An installed package of the pinned minor (0.x minors may break the API).
option(GLTF_USE_INSTALLED_DEPS "Use an installed vector_math of the pinned minor before fetching it" ON)
if(GLTF_USE_INSTALLED_DEPS)
    find_package(vector_math ${GLTF_VECTOR_MATH_VERSION}...<0.8 CONFIG QUIET)
    if(vector_math_FOUND)
        message(STATUS "vector_math ${vector_math_VERSION}: installed package (${vector_math_DIR})")
        return()
    endif()
endif()

include(FetchContent)

FetchContent_Declare(
    extern_vector_math

    GIT_REPOSITORY https://github.com/rusoleal/vector_math
    GIT_TAG        v${GLTF_VECTOR_MATH_VERSION}
)

FetchContent_GetProperties(extern_vector_math)

if(NOT extern_vector_math_POPULATED)
    set(CMAKE_POSITION_INDEPENDENT_CODE ON)

    message(STATUS "Fetching vector_math...")
    FetchContent_Populate(extern_vector_math)
    include_directories(${extern_vector_math_SOURCE_DIR}/inc)
    # Top level, it installs with gltf (a public dependency): the package
    # then has what gltfConfig.cmake looks for.
    if(PROJECT_IS_TOP_LEVEL)
        add_subdirectory(${extern_vector_math_SOURCE_DIR} ${extern_vector_math_BINARY_DIR})
    else()
        add_subdirectory(${extern_vector_math_SOURCE_DIR} ${extern_vector_math_BINARY_DIR} EXCLUDE_FROM_ALL)
    endif()
endif()
_gltf_vector_math_alias()
