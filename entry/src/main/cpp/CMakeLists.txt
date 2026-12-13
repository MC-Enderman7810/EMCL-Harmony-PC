# MJHL 原生 Java 运行时宿主
cmake_minimum_required(VERSION 3.5.0)
project(mjhl_jvruntime)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

include_directories(${NATIVERENDER_ROOT_PATH})

add_library(jvruntime SHARED jvruntime.cpp)
target_link_libraries(jvruntime PUBLIC libace_napi.z.so)
