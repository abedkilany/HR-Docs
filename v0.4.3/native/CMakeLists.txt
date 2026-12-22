cmake_minimum_required(VERSION 3.15)
project(hr_session_vault LANGUAGES CXX)
add_library(hr_session_vault SHARED session_vault.cpp)
target_compile_features(hr_session_vault PRIVATE cxx_std_17)
target_link_libraries(hr_session_vault PRIVATE Advapi32)
set_target_properties(hr_session_vault PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/out"
  MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
