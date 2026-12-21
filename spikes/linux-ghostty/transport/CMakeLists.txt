cmake_minimum_required(VERSION 3.22)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
    project(linux_ghostty_transport LANGUAGES C)
    enable_testing()
endif()

if(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux")
    message(FATAL_ERROR "The spike transport requires Linux")
endif()

find_package(PkgConfig REQUIRED)
pkg_check_modules(TRANSPORT_DEPS REQUIRED IMPORTED_TARGET gio-2.0 json-glib-1.0)

add_library(zen_attachment STATIC attachment.c frame.c server_json.c)
target_include_directories(zen_attachment PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(zen_attachment PUBLIC PkgConfig::TRANSPORT_DEPS)

add_executable(zen_attachment_tests attachment_tests.c)
target_link_libraries(zen_attachment_tests PRIVATE zen_attachment)
add_test(NAME zen_attachment_tests COMMAND zen_attachment_tests)
set_tests_properties(zen_attachment_tests PROPERTIES TIMEOUT 20)

foreach(target IN ITEMS zen_attachment zen_attachment_tests)
    set_target_properties(${target} PROPERTIES C_STANDARD 11 C_STANDARD_REQUIRED YES C_EXTENSIONS NO)
    target_compile_definitions(${target} PRIVATE _GNU_SOURCE)
    target_compile_options(${target} PRIVATE -Wall -Wextra -Werror)
endforeach()
