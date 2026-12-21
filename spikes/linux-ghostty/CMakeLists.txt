cmake_minimum_required(VERSION 3.22)
project(linux_ghostty_probe LANGUAGES C)

if(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux" OR NOT CMAKE_SYSTEM_PROCESSOR STREQUAL "x86_64"
   OR CMAKE_CROSSCOMPILING)
    message(FATAL_ERROR "This spike builds on native x86_64 Linux only")
endif()

find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK4 REQUIRED IMPORTED_TARGET gtk4)
pkg_check_modules(GTK4_WAYLAND QUIET IMPORTED_TARGET gtk4-wayland>=4.12)

set(ghostty_prefix "${CMAKE_CURRENT_BINARY_DIR}/ghostty-prefix")
set(ghostty_library "${ghostty_prefix}/lib/libghostty.so")
add_custom_target(ghostty_embedding
    COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/build-libghostty.sh" "${CMAKE_CURRENT_BINARY_DIR}"
    BYPRODUCTS "${ghostty_library}" "${ghostty_prefix}/include/ghostty.h"
    USES_TERMINAL
    VERBATIM
)

add_library(ghostty_internal SHARED IMPORTED)
set_target_properties(ghostty_internal PROPERTIES
    IMPORTED_LOCATION "${ghostty_library}"
    IMPORTED_SONAME "libghostty.so"
)

add_executable(linux_ghostty_probe probe.c)
set(keyboard_sources gtk_keyboard.c external_io.c)
add_executable(linux_ghostty_keyboard_sink_test keyboard_sink_test.c ${keyboard_sources})
set(hosts linux_ghostty_probe linux_ghostty_keyboard_sink_test)
add_test(NAME linux_ghostty_keyboard_sink
    COMMAND "${CMAKE_COMMAND}" -E env --unset=DISPLAY --unset=WAYLAND_DISPLAY
            GHOSTTY_LOG=stderr "$<TARGET_FILE:linux_ghostty_keyboard_sink_test>"
)
set_tests_properties(linux_ghostty_keyboard_sink PROPERTIES
    ENVIRONMENT_MODIFICATION "LD_LIBRARY_PATH=path_list_prepend:${ghostty_prefix}/lib"
    TIMEOUT 20
)
if(GTK4_WAYLAND_FOUND)
    add_executable(linux_ghostty_window window.c window_attachment.c ${keyboard_sources})
    target_link_libraries(linux_ghostty_window PRIVATE PkgConfig::GTK4_WAYLAND zen_attachment)
    list(APPEND hosts linux_ghostty_window)
else()
    message(STATUS "GTK 4.12+ with Wayland not found; building the headless probe and keyboard test only")
endif()
foreach(host IN LISTS hosts)
    add_dependencies(${host} ghostty_embedding)
    set_target_properties(${host} PROPERTIES
        C_STANDARD 11
        C_STANDARD_REQUIRED YES
        C_EXTENSIONS NO
        # dladdr needs the library address, not a PLT entry in the executable.
        POSITION_INDEPENDENT_CODE TRUE
    )
    target_compile_options(${host} PRIVATE -Wall -Wextra -Werror)
    target_compile_definitions(${host} PRIVATE
        _GNU_SOURCE GHOSTTY_LIBRARY_PATH="${ghostty_library}"
    )
    target_include_directories(${host} PRIVATE "${ghostty_prefix}/include")
    target_link_libraries(${host} PRIVATE PkgConfig::GTK4 ghostty_internal ${CMAKE_DL_LIBS})
endforeach()

enable_testing()
add_test(NAME linux_ghostty_probe
    COMMAND "${CMAKE_COMMAND}" -E env --unset=DISPLAY --unset=WAYLAND_DISPLAY
            GHOSTTY_LOG=stderr "$<TARGET_FILE:linux_ghostty_probe>"
)
set_tests_properties(linux_ghostty_probe PROPERTIES
    ENVIRONMENT_MODIFICATION "LD_LIBRARY_PATH=path_list_prepend:${ghostty_prefix}/lib"
    TIMEOUT 20
)

add_subdirectory(transport)

add_executable(linux_ghostty_attachment_grid_test attachment_grid_test.c)
set_target_properties(linux_ghostty_attachment_grid_test PROPERTIES
    C_STANDARD 11 C_STANDARD_REQUIRED YES C_EXTENSIONS NO
)
target_compile_options(linux_ghostty_attachment_grid_test PRIVATE -Wall -Wextra -Werror)
target_link_libraries(linux_ghostty_attachment_grid_test PRIVATE zen_attachment)
add_test(NAME linux_ghostty_attachment_grid COMMAND linux_ghostty_attachment_grid_test)
