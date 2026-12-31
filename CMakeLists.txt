#
# firebird (trunk)
#
#  This file has following organization:
#  1. cmake settings
#  2. project settings
#  3. packages
#  4. configure
#  5. compiler & linker settings
#  6. pre-build
#  7. build
#

################################################################################
#
# cmake settings
#
################################################################################

cmake_minimum_required(VERSION 3.16)

# In-source builds are not possible and so disabled.
if (${CMAKE_SOURCE_DIR} STREQUAL ${CMAKE_BINARY_DIR})
    message(FATAL_ERROR
        "CMake generation for Firebird is not possible within the source directory!"
        "\n Remove the CMakeCache.txt file and try again from another folder, e.g.:"
        "\n "
        "\n rm CMakeCache.txt"
        "\n mkdir build"
        "\n cd build"
        "\n cmake .."
    )
endif()

set(CMAKE_MODULE_PATH ${CMAKE_SOURCE_DIR}/builds/cmake)

if (NATIVE_BUILD_DIR)
    get_filename_component(NATIVE_BUILD_DIR ${NATIVE_BUILD_DIR} ABSOLUTE)
else()
    set(NATIVE_BUILD_DIR ${CMAKE_BINARY_DIR})
endif()

# Use solution folders.
set_property(GLOBAL PROPERTY USE_FOLDERS ON)
set_property(GLOBAL PROPERTY PREDEFINED_TARGETS_FOLDER "CMake Targets")

################################################################################
#
# project settings
#
################################################################################

project("firebird" C CXX)

###############
# ASI default settings
list(APPEND CMAKE_MODULE_PATH "$ENV{ASV_CMAKE}")
include(asv_cmake_defaults)
asv_cmake_defaults( )
###############

# Suppress warnings that are treated as errors by ASV cmake defaults
# Firebird code predates modern strict warning requirements
if (UNIX)
    add_compile_options(
        -Wno-conversion
        -Wno-implicit-fallthrough
        -Wno-narrowing
        -Wno-sign-conversion
        -Wno-deprecated-declarations
        -Wno-unused-parameter
        -Wno-class-memaccess
        -Wno-deprecated-copy
        -Wno-invalid-offsetof
        -Wno-parentheses
        -Wno-switch
        -Wno-type-limits
        -Wno-unused-variable
    )
endif()

# MSVC warning suppressions (equivalent to GCC -Wno-* flags above)
if (MSVC)
    add_compile_options(
        /wd4244  # conversion, possible loss of data
        /wd4267  # conversion from size_t
        /wd4018  # signed/unsigned mismatch
        /wd4146  # unary minus to unsigned
        /wd4805  # unsafe mix of type and bool
    )
endif()

# clang-cl (Linux cross build): match the native builds' -msse4 so the
# CRC32C intrinsics compile, and accept the std::allocator_traits
# specialization in common/classes/alloc.h, which MSVC allows.
if (MSVC AND CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    add_compile_options(
        $<$<COMPILE_LANGUAGE:C,CXX>:-msse4.2>
        $<$<COMPILE_LANGUAGE:CXX>:-Wno-invalid-specialization>
    )
endif()

########################################
# ASI build options
########################################

# Debug option - use system malloc for ASAN/Valgrind compatibility. Off by default: the engine
# relies on deleting a pool to free the blocks allocated from it, which system malloc cannot do,
# so this mode keeps every such block for the life of the process.
option(USE_SYSTEM_MALLOC "Use system malloc instead of custom memory pool" OFF)

# Build mode: CLIENT (default), EMBEDDED, or SERVER
# - CLIENT: Client library only (for connecting to remote server)
# - EMBEDDED: Client library + Engine13 plugin + dependencies (for embedded database use)
# - SERVER: Full server build with all tools
set(FIREBIRD_BUILD_MODE "EMBEDDED" CACHE STRING "Build mode: CLIENT (default), EMBEDDED, or SERVER")
set_property(CACHE FIREBIRD_BUILD_MODE PROPERTY STRINGS CLIENT EMBEDDED SERVER)

if (NOT FIREBIRD_BUILD_MODE MATCHES "^(EMBEDDED|CLIENT|SERVER)$")
    message(FATAL_ERROR "Invalid FIREBIRD_BUILD_MODE: '${FIREBIRD_BUILD_MODE}'. Must be EMBEDDED, CLIENT, or SERVER.")
endif()

########################################
# build type settings
########################################

# Define build mode
if (NOT DEFINED CMAKE_BUILD_TYPE OR "${CMAKE_BUILD_TYPE}" STREQUAL "")
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Choose the type of build.")
endif()

# Qt with MSVC does not have multiconfiguration option by default,
#  so we create it.
set(DEFAULT_CONFIGURATION)

# Set build types if none was specified
if (NOT DEFINED CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_CONFIGURATION_TYPES Debug Release MinSizeRel RelWithDebInfo)
    set(DEFAULT_CONFIGURATION ${CMAKE_BUILD_TYPE})
endif()

########################################
# Output directory settings
########################################

set(output_dir ${CMAKE_BINARY_DIR}/${PROJECT_NAME})
set(boot_dir ${CMAKE_BINARY_DIR}/src)

set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${output_dir})
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${output_dir})

# Detect multi-config generators (MSVC, Xcode, Ninja Multi-Config)
get_property(is_multi_config GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if (is_multi_config)
    set(output_dir ${output_dir}/$<CONFIG>)
    # For all multi-config generators, boot_dir needs $<CONFIG>
    # This ensures FIREBIRD env var matches where plugins are built
    set(boot_dir ${boot_dir}/$<CONFIG>)
endif()

if (MSVC AND DEFAULT_CONFIGURATION)
    foreach(conf ${CMAKE_CONFIGURATION_TYPES})
        string(TOUPPER ${conf} conf2)
        set(CMAKE_RUNTIME_OUTPUT_DIRECTORY_${conf2} ${CMAKE_RUNTIME_OUTPUT_DIRECTORY}/${DEFAULT_CONFIGURATION})
    endforeach()
endif()

if (XCODE OR (is_multi_config AND UNIX))
    # Multi-config on Unix (Xcode, Ninja Multi-Config)
    foreach(conf ${CMAKE_CONFIGURATION_TYPES})
        string(TOUPPER ${conf} conf2)
        set(CMAKE_LIBRARY_OUTPUT_DIRECTORY_${conf2} ${CMAKE_LIBRARY_OUTPUT_DIRECTORY}/${conf}/bin)
        set(CMAKE_RUNTIME_OUTPUT_DIRECTORY_${conf2} ${CMAKE_RUNTIME_OUTPUT_DIRECTORY}/${conf}/bin)
    endforeach()
elseif (UNIX)
    # Single-config on Unix
    set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${output_dir}/bin)
    set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${output_dir}/bin)
endif()

################################################################################
#
# packages
#
################################################################################

########################################
# icu
########################################

if (APPLE)
    # Use the ICU kept in extern/icu, the version the Windows build ships, never one
    # installed on the machine. The Windows archive holds the headers for both.
    set(ICU_MAC_DIR "${CMAKE_BINARY_DIR}/extern/icu")
    file(ARCHIVE_EXTRACT
        INPUT "${CMAKE_CURRENT_SOURCE_DIR}/extern/icu/icu_windows.zip"
        DESTINATION "${ICU_MAC_DIR}"
        PATTERNS "include/unicode/*"
    )
    set(ICU_INCLUDE_DIR "${ICU_MAC_DIR}/include")
    include_directories("${ICU_INCLUDE_DIR}")

    if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
        file(ARCHIVE_EXTRACT
            INPUT "${CMAKE_CURRENT_SOURCE_DIR}/extern/icu/icu_macos.zip"
            DESTINATION "${ICU_MAC_DIR}"
        )
        set(ICU_MAC_FILES)
        foreach(lib icudata icui18n icuuc)
            list(APPEND ICU_MAC_FILES "${ICU_MAC_DIR}/lib/lib${lib}.63.1.dylib")
        endforeach()
        # The engine loads ICU only from lib in the Firebird root, so the roots
        # that the build tools use need it too.
        foreach(root ${boot_dir} ${output_dir})
            foreach(conf ${CMAKE_CONFIGURATION_TYPES})
                string(REPLACE "$<CONFIG>" "${conf}" root_dir "${root}")
                file(COPY ${ICU_MAC_FILES} DESTINATION "${root_dir}/lib")
            endforeach()
        endforeach()
    endif()
elseif (UNIX)
    if (NOT ICU_INCLUDE_DIR)
        find_path(ICU_INCLUDE_DIR unicode/ucnv.h
            PATHS
                /usr/include
                /usr/include/x86_64-linux-gnu
                /usr/local/include
                /opt/local/include
                /usr/local/opt/icu4c/include
            CMAKE_FIND_ROOT_PATH_BOTH
        )
        if ("${ICU_INCLUDE_DIR}" STREQUAL "ICU_INCLUDE_DIR-NOTFOUND")
            message(FATAL_ERROR "ICU headers not found!")
        endif()
    endif()
    if (CMAKE_CROSSCOMPILING)
        execute_process(COMMAND ${CMAKE_COMMAND} -E copy_directory
            ${ICU_INCLUDE_DIR}/unicode
            ${CMAKE_BINARY_DIR}/unicode
        )
        set(ICU_INCLUDE_DIR ${CMAKE_BINARY_DIR})
    endif()
    set(ICU_INCLUDE_DIRS ${ICU_INCLUDE_DIR})
    include_directories(${ICU_INCLUDE_DIRS})

    # Find ICU libraries for embedded/server mode
    if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
        find_library(ICU_UC_LIB icuuc REQUIRED)
        find_library(ICU_DATA_LIB icudata REQUIRED)
        find_library(ICU_I18N_LIB icui18n REQUIRED)
        set(ICU_LIBRARIES ${ICU_UC_LIB} ${ICU_DATA_LIB} ${ICU_I18N_LIB})
    endif()
endif()

########################################
# zlib - use ported zlib-ng
########################################

if (ASV_PLAT_PORTS)
    set(_PORTS_PREFIX ${ASV_PLAT_PORTS})
elseif (WIN32)
    get_filename_component(_PORTS_PREFIX "${CMAKE_INSTALL_PREFIX}" DIRECTORY)
endif()

# link the ported zlib-ng through its config export, never a system zlib
if (NOT _PORTS_PREFIX)
    message(FATAL_ERROR "ASV_PLAT_PORTS is not set: cannot locate the ported zlib-ng")
endif()
find_package(ZLIB CONFIG REQUIRED PATHS "${_PORTS_PREFIX}/zlib-ng" NO_DEFAULT_PATH)

################################################################################
#
# configure
#
################################################################################

include(Configure)

if (FREEBSD)
    # temporary
    set(CMAKE_INSTALL_PREFIX ${CMAKE_BINARY_DIR})
endif()

# NOTE: CMAKE_INSTALL_PREFIX already includes project name when install_pkg_as_subdir=True
set(FB_PREFIX ${CMAKE_INSTALL_PREFIX})
# Build-time Firebird tools must not depend on the system service lock
# directory, which is normally private to the firebird user.
set(FB_LOCK_DIR "${CMAKE_BINARY_DIR}/firebird-lock")
file(MAKE_DIRECTORY "${FB_LOCK_DIR}")
set(FB_IPC_NAME "FirebirdIPI")
set(FB_LOGFILENAME "firebird.log")
set(FB_SERVICE_NAME "gds_db")
set(FB_SERVICE_PORT 3050)

if (WIN32)
    set(FB_PREFIX "c:\\\\Program Files\\\\Firebird\\\\")
    set(FB_IPC_NAME "FIREBIRD")
endif()

# Additional directory definitions for autoconfig.h
set(FB_TZDATADIR "")

set(AUTOCONFIG_SRC ${CMAKE_SOURCE_DIR}/src/include/gen/autoconfig.h.in)
set(AUTOCONFIG ${CMAKE_BINARY_DIR}/src/include/gen/autoconfig.h)
configure_file(${AUTOCONFIG_SRC} ${AUTOCONFIG} @ONLY)

################################################################################
#
# compiler & linker settings
#
################################################################################

# DEV_BUILD only in Debug (matches vcxproj behavior)
# Enables fb_assert, debug allocator, extra validation — inappropriate for Release
add_compile_definitions($<$<CONFIG:Debug>:DEV_BUILD>)

# SuperServer architecture — matches vcxproj which defines this unconditionally
# Affects page lock behavior (cch.cpp) and relative path expansion (isc_file.cpp)
add_compile_definitions(SUPERSERVER)

if (WIN32)
    set(OS_DIR win32)
    set(VERSION_RC ${CMAKE_SOURCE_DIR}/src/jrd/version.rc)

    if (MSVC)
        set(disable_msvc_warnings "/wd4996")
        set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} /MP ${disable_msvc_warnings}")
        set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} /MP ${disable_msvc_warnings}")

        # Use pure C++ ttmath implementation (avoid x64 MASM assembly)
        add_definitions(-DTTMATH_NOASM)

        if (MSVC_STATIC_RUNTIME)
            set(CMAKE_C_FLAGS_DEBUG "${CMAKE_C_FLAGS_DEBUG} /MTd")
            set(CMAKE_C_FLAGS_RELEASE "${CMAKE_C_FLAGS_RELEASE} /MT")
            set(CMAKE_CXX_FLAGS_DEBUG "${CMAKE_CXX_FLAGS_DEBUG} /MTd")
            set(CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE} /MT")
        endif()
    endif(MSVC)

    set(LIB_Ws2_32 Ws2_32)
    set(LIB_comctl32 comctl32)
    set(LIB_mpr mpr)
    set(LIB_version version)
endif(WIN32)

if (MINGW)
    # clear unix-style prefixes
    set(CMAKE_SHARED_LIBRARY_PREFIX)
    set(CMAKE_SHARED_MODULE_PREFIX)
    set(CMAKE_STATIC_LIBRARY_PREFIX)

    add_definitions(-D_WIN32_WINNT=0x0600)
    set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -msse4 -std=gnu++23")
endif()

if (UNIX)
    set(OS_DIR posix)

    set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -fPIC")
    set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fPIC -msse4 -std=gnu++23")
    # Every Firebird module defines the global operator new and unsized operator delete over its
    # memory pool (alloc.cpp). A sized delete bypasses that pool: the bundled re2 and libcds call
    # libstdc++'s, and in debug builds alloc.h's own sized delete takes file/line parameters, so it
    # does not replace the standard one either. Either way libstdc++ or a sanitizer frees a pool
    # block with free(). Without sized deallocation every delete calls the module's own.
    set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fno-sized-deallocation")


    if (NOT CMAKE_CROSSCOMPILING)
        set(LIB_readline readline)
    endif()
    if (NOT FREEBSD)
        set(LIB_dl dl)
    endif()
endif()

if (NOT LINUX AND NOT WIN32 AND (CLANG OR IOS))
    set(LIB_iconv iconv)
endif()

# A Darwin cross build must not search the build host's /usr/local; libcds
# also turns every link directory into a runpath of its dylib.
if (FREEBSD OR (APPLE AND NOT CMAKE_CROSSCOMPILING))
    include_directories(/usr/local/include)
    link_directories(/usr/local/lib)
endif()

if (APPLE)
    set(OS_DIR darwin)

    if (NOT CMAKE_CROSSCOMPILING)
        include_directories(/opt/local/include)
        link_directories(/opt/local/lib)
        link_directories(/usr/local/opt/icu4c/lib)
    endif()

    find_library(LIB_CoreFoundation CoreFoundation)
elseif (UNIX)
    set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -pthread")
endif()

################################################################################
#
# pre-build
#
################################################################################

if (WIN32)
    # ICU version for Windows (ICU 63.1)
    set(ICU_VERSION "63")

    # Keep generated ICU files with the projects that consume them. A clean
    # source checkout may replace the source tree between configure and build.
    set(ICU_WIN_DIR "${CMAKE_BINARY_DIR}/extern/icu")
    if (CMAKE_SIZEOF_VOID_P EQUAL 8)
        set(ICU_WIN_ARCH x64)
    else()
        set(ICU_WIN_ARCH Win32)
    endif()
    set(ICU_WIN_BIN "${ICU_WIN_DIR}/${ICU_WIN_ARCH}/Release/bin")
    set(ICU_WIN_DATA "${ICU_WIN_DIR}/data/icudt${ICU_VERSION}l.dat")
    file(ARCHIVE_EXTRACT
        INPUT "${CMAKE_CURRENT_SOURCE_DIR}/extern/icu/icu_windows.zip"
        DESTINATION "${ICU_WIN_DIR}"
    )
    file(ARCHIVE_EXTRACT
        INPUT "${CMAKE_CURRENT_SOURCE_DIR}/extern/icu/icudt.zip"
        DESTINATION "${ICU_WIN_DIR}/data"
    )
    set(ICU_INCLUDE_DIR "${ICU_WIN_DIR}/include")
    include_directories("${ICU_INCLUDE_DIR}")
    set(ICU_WIN_FILES "${ICU_WIN_DATA}")
    foreach(lib icudt icuin icuuc)
        list(APPEND ICU_WIN_FILES "${ICU_WIN_BIN}/${lib}${ICU_VERSION}.dll")
    endforeach()

    # zlib - use ported zlib via find_package, no extraction needed
endif()

if (UNIX)
    file(GLOB vers_src "${CMAKE_SOURCE_DIR}/builds/posix/*.vers")
    foreach(f ${vers_src})
        get_filename_component(name ${f} NAME)
        set(name ${CMAKE_BINARY_DIR}/builds/posix/${name})

        if (AIX)
            file(WRITE ${name} "#!\n")
        elseif (LINUX)
            file(WRITE ${name} "{\nglobal:\n")
        endif()

        file(STRINGS ${f} strings)
        foreach(s ${strings})
            string(REGEX REPLACE "#.*$" "" s "${s}")
            string(STRIP "${s}" s)
            if (NOT "${s}" STREQUAL "")
                if (AIX)
                    file(APPEND ${name} "\t${s}\n")
                elseif (APPLE)
                    file(APPEND ${name} "\t_${s}\n")
                elseif (HPUX)
                    file(APPEND ${name} "+e ${s}\n")
                else()
                    file(APPEND ${name} "\t${s};\n")
                endif()
            endif()
        endforeach()

        if (LINUX)
            file(APPEND ${name} "local:\n\t*;\n};\n")
        endif()
    endforeach()
endif()

################################################################################
#
# build
#
################################################################################

include(BuildFunctions)

# Boot/master commands now use cmake -E env directly in add_custom_command

crosscompile_prebuild_steps()

include_directories("extern/libtommath")
include_directories("extern/libtomcrypt/src/headers")
include_directories("extern/decNumber")
# zlib - using ported zlib via find_package, include set above
include_directories("extern/libcds")
include_directories("extern/re2")

include_directories("src/include")
include_directories("src/include/gen")
include_directories("${CMAKE_CURRENT_BINARY_DIR}/src/include")
include_directories("${CMAKE_CURRENT_BINARY_DIR}/src/include/gen")

########################################
# LIBRARY libtommath
########################################

file(GLOB libtommath_src "extern/libtommath/*.c" "extern/libtommath/*.h")

add_library             (libtommath ${libtommath_src})
project_group           (libtommath Extern)


########################################
# LIBRARY libtomcrypt
########################################

file(GLOB_RECURSE libtomcrypt_src "extern/libtomcrypt/src/*")
list(FILTER libtomcrypt_src EXCLUDE REGEX ".*aes_tab.c")
list(FILTER libtomcrypt_src EXCLUDE REGEX ".*whirltab.c")
list(FILTER libtomcrypt_src EXCLUDE REGEX ".*sober128tab.c")

add_library                 (libtomcrypt ${libtomcrypt_src})
target_compile_definitions  (libtomcrypt PRIVATE LTC_NO_ROLC LTC_SOURCE)
project_group               (libtomcrypt Extern)


########################################
# LIBRARY decNumber
########################################

file(GLOB_RECURSE decNumber_src "extern/decNumber/*.c" "extern/decNumber/*.h")
list(FILTER decNumber_src EXCLUDE REGEX ".*decBasic.c")
list(FILTER decNumber_src EXCLUDE REGEX ".*decCommon.c")

add_library                 (decNumber ${decNumber_src})
project_group               (decNumber Extern)


########################################
# EXECUTABLE btyacc
########################################

file(GLOB btyacc_src "extern/btyacc/*.c" "extern/btyacc/*.h")

if (NOT CMAKE_CROSSCOMPILING AND NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")

add_executable          (btyacc ${btyacc_src})
project_group           (btyacc Extern)
set_output_directory    (btyacc . CURRENT_DIR)

endif() # if (NOT CMAKE_CROSSCOMPILING AND NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")

########################################
# LIBRARY re2 (for SimilarToRegex)
########################################

if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    set(RE2_BUILD_TESTING OFF CACHE BOOL "" FORCE)
    add_subdirectory("extern/re2")
    project_group(re2 Extern)
endif()

########################################
# LIBRARY cds (for concurrent data structures)
########################################

if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    set(WITH_TESTS OFF CACHE BOOL "" FORCE)
    add_subdirectory("extern/libcds")
    project_group(cds Extern)
    project_group(cds-s Extern)

    # Fix MSVC build: libcds only sets these for MINGW
    if (MSVC)
        target_compile_definitions(cds PRIVATE CDS_BUILD_LIB)
        target_compile_definitions(cds-s PUBLIC CDS_BUILD_STATIC_LIB)
    endif()
endif()

########################################
# EXECUTABLE cloop
########################################

file(GLOB cloop_src "extern/cloop/src/cloop/*.cpp" "extern/cloop/src/cloop/*.h")

if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
add_executable          (cloop ${cloop_src})
project_group           (cloop Extern)
endif()

########################################
# subdirectories
########################################

option(FIREBIRD_BUILD_EXAMPLES "Build example programs and databases" ON)
if (FIREBIRD_BUILD_EXAMPLES AND NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    add_subdirectory("examples")
endif()
add_subdirectory("src")


################################################################################
