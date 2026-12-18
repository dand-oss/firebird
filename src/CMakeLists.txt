#
# firebird (trunk)
#
#  This file has following organization:
#  1. preprocess
#  2. custom build steps (file generators)
#  3. libraries
#  4. shared libraries
#  5. executables
#  6. subdirectories
#  7. copy other files to output dir (docs, includes, ...)
#

include(SourceGroups)

set_generated_directory()

################################################################################
#
# PREPROCESS
#
################################################################################

########################################
# PREPROCESS epp boot and master files
########################################

set(epp_boot_internal_files
    burp/backup.epp
    burp/restore.epp
    burp/OdsDetection.epp
)
set(epp_boot_ocxx_files
    isql/extract.epp
    isql/isql.epp
    isql/show.epp
)
set(epp_boot_files
    alice/alice_meta.epp
    gpre/std/gpre_meta.epp
    utilities/stats.epp
    yvalve/array.epp
    yvalve/blob.epp
    utilities/gstat/dba.epp
)
set(epp_boot_gds_files
    dsql/metd.epp
    dsql/DdlNodes.epp
    dsql/PackageNodes.epp
    jrd/dfw.epp
    jrd/dpm.epp
    jrd/dyn_util.epp
    jrd/fun.epp
    jrd/grant.epp
    jrd/ini.epp
    jrd/met.epp
    jrd/scl.epp
    jrd/Function.epp
)
set(epp_master_files
    auth/SecurityDatabase/LegacyManagement.epp
)

if (NOT CMAKE_CROSSCOMPILING AND NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")

# Boot phase uses gpre_boot (built without databases)
epp_process(boot    epp_boot_internal_files gpre_boot -lang_internal -n -ids -ocxx -m)
epp_process(boot    epp_boot_ocxx_files     gpre_boot -lang_internal -n -ids -ocxx)
epp_process(boot    epp_boot_files          gpre_boot -n -m)
epp_process(boot    epp_boot_gds_files      gpre_boot -n -ids -gds_cxx)

# Master phase uses boot_gpre (full gpre with database access)
epp_process(master  epp_boot_internal_files boot_gpre -n -m -ids -ocxx -m)
epp_process(master  epp_boot_ocxx_files     boot_gpre -n -ids -ocxx)
epp_process(master  epp_boot_files          boot_gpre -n -m)
epp_process(master  epp_boot_gds_files      boot_gpre -n -ids -gds_cxx)
epp_process(master  epp_master_files        boot_gpre -n -m)


################################################################################
#
# CUSTOM BUILD STEPS
#
################################################################################

if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")

########################################
# Boot environment setup
# Copy firebird.msg and firebird.conf to boot_dir for boot tools
########################################

add_custom_command(
    OUTPUT ${boot_dir}/firebird.msg
    DEPENDS ${CMAKE_SOURCE_DIR}/share/firebird.msg
    COMMAND ${CMAKE_COMMAND} -E make_directory ${boot_dir}
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
        ${CMAKE_SOURCE_DIR}/share/firebird.msg
        ${boot_dir}/firebird.msg
    COMMENT "Copying firebird.msg to boot directory"
)
add_custom_command(
    OUTPUT ${boot_dir}/firebird.conf
    COMMAND ${CMAKE_COMMAND} -E make_directory ${boot_dir}
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
        ${CMAKE_SOURCE_DIR}/builds/install/misc/firebird.conf
        ${boot_dir}/firebird.conf
    COMMENT "Copying firebird.conf to boot directory"
)
# Create explicit target for boot environment to ensure proper dependency ordering
add_custom_target(boot_environment
    DEPENDS
        ${boot_dir}/firebird.msg
        ${boot_dir}/firebird.conf
)
project_group(boot_environment "Boot/Custom build steps")

# Boot tool environment - sets FIREBIRD and library paths for shared library loading
# This is used by all boot tool invocations via cmake -E env
# Note: boot_dir already includes $<CONFIG> for multi-config generators (set in CMakeLists.txt)
if (WIN32)
    # No PATH needed - Windows finds DLLs in same directory as EXE
    set(BOOT_ENV ${CMAKE_COMMAND} -E env "FIREBIRD=${boot_dir}" "ASAN_OPTIONS=detect_leaks=0")
else()
    set(BOOT_ENV ${CMAKE_COMMAND} -E env "FIREBIRD=${boot_dir}" "FIREBIRD_LOCK=${FB_LOCK_DIR}" "ASAN_OPTIONS=detect_leaks=0")
    set(BOOT_ENV ${BOOT_ENV} "PATH=${boot_dir}/bin:$ENV{PATH}" "LD_LIBRARY_PATH=${boot_dir}/lib:${boot_dir}:$<TARGET_FILE_DIR:ZLIB::ZLIB>")
endif()

########################################
# BUILD STEP databases
########################################

set(msgs_src
    ${CMAKE_CURRENT_SOURCE_DIR}/msgs/sqlstates.sql
)
set(databases_src
    ${CMAKE_CURRENT_SOURCE_DIR}/dbs/security.sql
)

# Create SQL files for database creation at configure time
# Using shell redirect (>) in COMMAND doesn't work with VERBATIM on Windows
set(create_db_security_sql ${CMAKE_CURRENT_BINARY_DIR}/create_db_security.sql)
set(create_db_metadata_sql ${CMAKE_CURRENT_BINARY_DIR}/create_db_metadata.sql)
file(WRITE ${create_db_security_sql} "create database 'security_.fdb' user 'SYSDBA' password 'masterkey';\n")
file(WRITE ${create_db_metadata_sql} "create database 'metadata_.fdb' user 'SYSDBA' password 'masterkey';\n")

add_custom_command(
    OUTPUT ${boot_dir}/security.fdb
    DEPENDS
        $<TARGET_FILE:boot_isql>
        $<TARGET_FILE:boot_gfix>
        $<TARGET_FILE:boot_engine>
        ${CMAKE_CURRENT_SOURCE_DIR}/dbs/security.sql
        ${boot_dir}/firebird.msg
        ${boot_dir}/firebird.conf
    VERBATIM
    WORKING_DIRECTORY ${boot_dir}
    #
    COMMAND ${CMAKE_COMMAND} -E remove security.fdb
    COMMAND ${CMAKE_COMMAND} -E remove security_.fdb
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_isql> -q -i ${create_db_security_sql}
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_gfix> -user SYSDBA -password masterkey -write async security_.fdb
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_isql> -q -user SYSDBA -password masterkey security_.fdb -i ${CMAKE_CURRENT_SOURCE_DIR}/dbs/security.sql
    COMMAND ${CMAKE_COMMAND} -E copy_if_different security_.fdb security.fdb
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_gfix> -user SYSDBA -password masterkey -write sync security.fdb
    COMMENT "Generating security.fdb"
)
add_custom_command(
    OUTPUT ${boot_dir}/metadata.fdb
    DEPENDS
        $<TARGET_FILE:boot_isql>
        $<TARGET_FILE:boot_gfix>
        $<TARGET_FILE:boot_engine>
        ${boot_dir}/firebird.msg
        ${boot_dir}/firebird.conf
    VERBATIM
    WORKING_DIRECTORY ${boot_dir}
    #
    COMMAND ${CMAKE_COMMAND} -E remove metadata.fdb
    COMMAND ${CMAKE_COMMAND} -E remove metadata_.fdb
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_isql> -q -i ${create_db_metadata_sql}
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_gfix> -user SYSDBA -password masterkey -sql_dialect 1 metadata_.fdb
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_gfix> -user SYSDBA -password masterkey -mode read_only metadata_.fdb
    COMMAND ${CMAKE_COMMAND} -E copy_if_different metadata_.fdb metadata.fdb
    COMMENT "Generating metadata.fdb"
)
add_custom_target(databases
    DEPENDS
        boot_engine
        ${boot_dir}/metadata.fdb
        ${boot_dir}/security.fdb
    SOURCES
        ${databases_src}
)
add_dependencies(databases boot_environment)
project_group(databases "Boot/Custom build steps")


########################################
# BUILD STEP messages (SERVER mode only - needs build_msg and codes)
########################################

if (FIREBIRD_BUILD_MODE STREQUAL "SERVER")

add_custom_command(
    OUTPUT firebird.msg
    DEPENDS
        build_msg
        msg_fdb
        $<TARGET_FILE:yvalve>
    #
    COMMAND ${CMAKE_COMMAND} -E remove firebird.msg
    COMMAND ${BOOT_ENV} $<TARGET_FILE:build_msg> -D msg.fdb -P ${CMAKE_CURRENT_BINARY_DIR}/ -F firebird.msg -L all
    COMMAND ${BOOT_ENV} $<TARGET_FILE:build_msg> -D msg.fdb -P ${CMAKE_CURRENT_BINARY_DIR}/ -F firebird.msg
    COMMAND ${CMAKE_COMMAND} -E copy_if_different firebird.msg ${output_dir}/firebird.msg
    # Also copy to yvalve's directory for VS builds where paths differ
    COMMAND ${CMAKE_COMMAND} -E copy_if_different firebird.msg $<TARGET_FILE_DIR:yvalve>/firebird.msg
)
add_custom_command(
    OUTPUT codes_headers.dummy
    DEPENDS
        codes
        msg_fdb
    COMMENT ""
    #
    COMMAND ${CMAKE_COMMAND} -E touch codes_headers.dummy
    COMMAND ${CMAKE_COMMAND} -E echo Building codes header...
    COMMAND ${BOOT_ENV} $<TARGET_FILE:codes> ${CMAKE_CURRENT_SOURCE_DIR}/include/gen ${CMAKE_SOURCE_DIR}/lang_helpers
)
add_custom_target(messages ALL DEPENDS firebird.msg codes_headers.dummy)
project_group(messages "Boot/Custom build steps")

else() # EMBEDDED or CLIENT mode - use pre-built firebird.msg

# For non-SERVER builds, copy pre-built firebird.msg to output directory
# This is needed for isql to display proper error messages when building empbuild.fdb
add_custom_command(
    OUTPUT ${output_dir}/firebird.msg
    DEPENDS ${CMAKE_SOURCE_DIR}/share/firebird.msg $<TARGET_FILE:yvalve>
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
        ${CMAKE_SOURCE_DIR}/share/firebird.msg
        ${output_dir}/firebird.msg
    # Also copy to yvalve's directory for VS builds where paths differ
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
        ${CMAKE_SOURCE_DIR}/share/firebird.msg
        $<TARGET_FILE_DIR:yvalve>/firebird.msg
    COMMENT "Copying pre-built firebird.msg to output directory"
)
# boot_dir copies are handled at top of this block (before databases)
add_custom_target(messages ALL DEPENDS ${output_dir}/firebird.msg)
project_group(messages "Boot/Custom build steps")

endif() # if (FIREBIRD_BUILD_MODE STREQUAL "SERVER") - messages

########################################
# BUILD STEP msg_fdb
# Restore msg.fdb from pre-built backup (SQL source files not in repo)
########################################

add_custom_command(
    OUTPUT ${boot_dir}/msg.fdb
    VERBATIM
    WORKING_DIRECTORY ${boot_dir}
    DEPENDS
        $<TARGET_FILE:boot_gbak>
        $<TARGET_FILE:boot_engine>
        ${CMAKE_SOURCE_DIR}/builds/misc/msg.gbak
        ${boot_dir}/firebird.msg
        ${boot_dir}/firebird.conf
    COMMAND ${CMAKE_COMMAND} -E remove -f msg.fdb
    COMMAND ${BOOT_ENV} $<TARGET_FILE:boot_gbak> -c -REP ${CMAKE_SOURCE_DIR}/builds/misc/msg.gbak msg.fdb
    COMMENT "Restoring msg.fdb from backup"
)
add_custom_target(msg_fdb
    DEPENDS
        boot_engine
        ${boot_dir}/msg.fdb
)
add_dependencies(msg_fdb boot_environment)
project_group(msg_fdb "Boot/Custom build steps")

endif() # if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT") - databases, messages

########################################
# BUILD_STEP parse
########################################

set(parse_src
    ${CMAKE_CURRENT_SOURCE_DIR}/dsql/parse.y
    ${CMAKE_CURRENT_SOURCE_DIR}/dsql/btyacc_fb.ske
)

# Pre-generated parser files for Windows compatibility
# On Windows: use pre-generated files from source tree (matches official build behavior)
# On Unix: regenerate from parse.y using CMake scripts
if (WIN32 OR APPLE)
    # Windows and Darwin builds use the pre-generated parser files
    # parse.h is in src/include/gen/parse.h (same location as official Windows build)
    # dsql_parse.cpp is compiled directly from pregenerated directory
    set(PARSER_CPP_FILE ${CMAKE_CURRENT_SOURCE_DIR}/dsql/pregenerated/dsql_parse.cpp)
    add_custom_target(parse SOURCES ${parse_src})
    message(STATUS "*** Using pregenerated parser (source tree) ***")
else()
    # Unix: Generate parser using CMake scripts
    set(PARSER_CPP_FILE ${GENERATED_DIR}/dsql/parse.cpp)
    add_custom_command(
        OUTPUT y_tab.h y_tab.c
        DEPENDS
            btyacc
            ${parse_src}
            ${CMAKE_SOURCE_DIR}/builds/cmake/GenerateParser.cmake
            ${CMAKE_SOURCE_DIR}/builds/cmake/FixParserTokens.cmake
        COMMAND ${CMAKE_COMMAND}
            -D PARSE_Y_FILE=${CMAKE_CURRENT_SOURCE_DIR}/dsql/parse.y
            -D OUTPUT_DIR=${CMAKE_CURRENT_BINARY_DIR}
            -P ${CMAKE_SOURCE_DIR}/builds/cmake/GenerateParser.cmake
        COMMAND $<TARGET_FILE:btyacc> -l -d -S ${CMAKE_CURRENT_SOURCE_DIR}/dsql/btyacc_fb.ske y.y
        COMMAND ${CMAKE_COMMAND}
            -D OUTPUT_DIR=${CMAKE_CURRENT_BINARY_DIR}
            -P ${CMAKE_SOURCE_DIR}/builds/cmake/FixParserTokens.cmake
        COMMAND ${CMAKE_COMMAND} -E copy_if_different y_tab.h include/gen/parse.h
        COMMAND ${CMAKE_COMMAND} -E copy_if_different y_tab.c dsql/parse.cpp
        COMMENT "Generating parse.cpp, parse.h"
    )
    add_custom_target(parse
        DEPENDS y_tab.h y_tab.c
        SOURCES ${parse_src} y_tab.h y_tab.c
    )
    set_source_files_properties(dsql/parse.cpp include/gen/parse.h PROPERTIES GENERATED TRUE)

    add_custom_target(check_parser ALL
        COMMAND ${CMAKE_COMMAND} -E compare_files
            ${CMAKE_CURRENT_BINARY_DIR}/y_tab.c
            ${CMAKE_CURRENT_SOURCE_DIR}/dsql/pregenerated/dsql_parse.cpp
        COMMAND ${CMAKE_COMMAND} -E compare_files
            ${CMAKE_CURRENT_BINARY_DIR}/y_tab.h
            ${CMAKE_CURRENT_SOURCE_DIR}/dsql/pregenerated/dsql_parse.h
        DEPENDS parse
        COMMENT "Checking pre-generated parser freshness"
    )
endif()
project_group(parse "Boot/Custom build steps")


########################################
# BUILD_STEP UpdateCloopInterfaces
########################################

# Generated header goes to build directory (source may be read-only on Windows)
set(CLOOP_OUTPUT_DIR ${CMAKE_BINARY_DIR}/src/include/firebird)
set(CLOOP_OUTPUT_FILE ${CLOOP_OUTPUT_DIR}/IdlFbInterfaces.h)

if (WIN32)
    # On Windows, run cloop directly without env wrapper
    add_custom_command(
        OUTPUT ${CLOOP_OUTPUT_FILE}
        DEPENDS
            cloop
            ${CMAKE_CURRENT_SOURCE_DIR}/include/firebird/FirebirdInterface.idl
        COMMAND ${CMAKE_COMMAND} -E make_directory ${CLOOP_OUTPUT_DIR}
        COMMAND $<TARGET_FILE:cloop>
                ${CMAKE_CURRENT_SOURCE_DIR}/include/firebird/FirebirdInterface.idl
                c++
                ${CLOOP_OUTPUT_FILE}
                IDL_FB_INTERFACES_H Firebird I
        COMMENT "Updating cloop interfaces..."
    )
else()
    add_custom_command(
        OUTPUT ${CLOOP_OUTPUT_FILE}
        DEPENDS
            cloop
            ${CMAKE_CURRENT_SOURCE_DIR}/include/firebird/FirebirdInterface.idl
        # Disable leak detection for cloop - it's a code generator that intentionally
        # doesn't free AST objects (they live until process exit)
        COMMAND ${CMAKE_COMMAND} -E make_directory ${CLOOP_OUTPUT_DIR}
        COMMAND ${CMAKE_COMMAND} -E env ASAN_OPTIONS=detect_leaks=0 $<TARGET_FILE:cloop>
                ${CMAKE_CURRENT_SOURCE_DIR}/include/firebird/FirebirdInterface.idl
                c++
                ${CLOOP_OUTPUT_FILE}
                IDL_FB_INTERFACES_H Firebird I
        COMMENT "Updating cloop interfaces..."
    )
endif()
add_custom_target(UpdateCloopInterfaces
    DEPENDS ${CLOOP_OUTPUT_FILE}
    SOURCES ${CMAKE_CURRENT_SOURCE_DIR}/include/firebird/FirebirdInterface.idl
)
project_group(UpdateCloopInterfaces "Boot/Custom build steps")

endif() # if (NOT CMAKE_CROSSCOMPILING AND NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")

########################################
# BUILD_STEP parse (cross-compile fallback)
########################################

# Cross builds skip the block above (it requires running btyacc on the
# host); set PARSER_CPP_FILE to the pre-generated parser so engine_common
# has the symbols. Native builds set it inside the block above.
if (CMAKE_CROSSCOMPILING AND NOT DEFINED PARSER_CPP_FILE)
    set(PARSER_CPP_FILE ${CMAKE_CURRENT_SOURCE_DIR}/dsql/pregenerated/dsql_parse.cpp)
endif()

################################################################################
#
# LIBRARIES
#
################################################################################

if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
########################################
# LIBRARY boot_alice
########################################

file(GLOB alice_src "alice/*.cpp" "alice/*.h")

set(alice_generated_src
    alice/alice_meta.epp
)
add_epp_suffix(alice_generated_src boot)
add_epp_suffix(alice_generated_src master)

if (NOT CMAKE_CROSSCOMPILING)

add_library                 (boot_alice ${alice_src} ${alice_generated_src_boot})
project_group               (boot_alice Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)


########################################
# LIBRARY alice
########################################

add_library                 (alice ${alice_src} ${alice_generated_src_master})


########################################
# LIBRARY boot_burp
########################################

file(GLOB burp_src "burp/*.cpp" "burp/*.h")

set(burp_generated_src
    burp/backup.epp
    burp/OdsDetection.epp
    burp/restore.epp
)
add_epp_suffix(burp_generated_src boot)
add_epp_suffix(burp_generated_src master)

if (NOT CMAKE_CROSSCOMPILING)

add_library                 (boot_burp ${burp_src} ${burp_generated_src_boot})
target_link_libraries       (boot_burp PRIVATE ZLIB::ZLIB)
project_group               (boot_burp Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)


########################################
# LIBRARY burp
########################################

add_library                 (burp ${burp_src} ${burp_generated_src_master})
target_link_libraries       (burp PRIVATE ZLIB::ZLIB)

endif() # if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")


########################################
# LIBRARY common
########################################

file(GLOB common_src "common/*.cpp" "common/classes/*.cpp" "common/config/*.cpp" "common/os/${OS_DIR}/*.cpp" "common/sha2/*.cpp")
file(GLOB_RECURSE common_include "common/*.h")

# SimilarToRegex requires re2 library - only needed for server
if (FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    list(FILTER common_src EXCLUDE REGEX ".*SimilarToRegex.cpp$")
endif()

if (APPLE)
    file(GLOB common_os_src "common/os/posix/*.cpp" "common/os/darwin/*.m")
    list(REMOVE_ITEM common_os_src ${CMAKE_CURRENT_BINARY_DIR}/common/os/posix/mod_loader.cpp)
endif()

add_library                 (common ${common_src} ${common_os_src} ${common_include})
target_link_libraries       (common ${LIB_mpr} libtommath libtomcrypt decNumber ZLIB::ZLIB)
if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    add_dependencies_cc     (common UpdateCloopInterfaces)
endif()
if (UNIX)
    target_link_libraries(common dl)
endif()
# RE2 library for SimilarToRegex (non-CLIENT builds)
if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    target_link_libraries(common re2)
endif()

if (NOT CMAKE_CROSSCOMPILING)
    add_executable(check_alloc EXCLUDE_FROM_ALL common/classes/alloc_test.cpp)
    target_link_libraries(check_alloc PRIVATE common yvalve)
    target_link_options(check_alloc PRIVATE "-Wl,-rpath,${CMAKE_BINARY_DIR}/firebird/Release/lib")
endif()

if (TARGET check_parser)
    add_custom_target(check ALL
        COMMAND check_alloc
        DEPENDS check_alloc check_parser
    )
endif()

# Use system malloc for ASAN/Valgrind compatibility
if(USE_SYSTEM_MALLOC)
    target_compile_definitions(common PRIVATE USE_SYSTEM_MALLOC)
endif()


################################################################################
#
# SHARED LIBRARIES
#
################################################################################

########################################
# SHARED LIBRARY boot_yvalve
########################################

file(GLOB yvalve_src "yvalve/*.cpp" "yvalve/config/os/${OS_DIR}/*.c*")
file(GLOB_RECURSE yvalve_include "yvalve/*.h")

set(yvalve_src ${yvalve_src}
    auth/SecureRemotePassword/client/SrpClient.cpp
    auth/SecurityDatabase/LegacyClient.cpp
    plugins/crypt/arc4/Arc4.cpp
    remote/client/BlrFromMessage.cpp
    remote/client/interface.cpp
)
add_src_win32(yvalve_src
    jrd/os/win32/ibinitdll.cpp
)
# ASI: These .epp files don't exist - the .cpp versions are already in yvalve_src via glob
#set(yvalve_generated_src
#    yvalve/array.epp
#    yvalve/blob.epp
#)
#add_epp_suffix(yvalve_generated_src boot)
#add_epp_suffix(yvalve_generated_src master)

add_library                 (yvalve_common OBJECT ${yvalve_src} ${yvalve_include})
target_link_libraries       (yvalve_common PRIVATE ZLIB::ZLIB)
if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    add_dependencies_cc     (yvalve_common parse UpdateCloopInterfaces)
endif()

if (NOT CMAKE_CROSSCOMPILING AND NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")

add_library                 (boot_yvalve SHARED $<TARGET_OBJECTS:yvalve_common> ${VERSION_RC})
target_link_libraries       (boot_yvalve
    PRIVATE remote
    PRIVATE common
    PUBLIC ${LIB_Ws2_32}
    PUBLIC ${LIB_readline}
    PUBLIC ${LIB_dl}
    PUBLIC ${LIB_iconv}
    PUBLIC ${LIB_CoreFoundation}
)
set_exported_symbols        (boot_yvalve firebird)
set_output_directory        (boot_yvalve . CURRENT_DIR)
set_output_directory_unix   (boot_yvalve lib CURRENT_DIR)
project_group               (boot_yvalve Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING AND NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")


########################################
# SHARED LIBRARY yvalve
########################################

add_library                 (yvalve SHARED $<TARGET_OBJECTS:yvalve_common> ${VERSION_RC})
target_link_libraries       (yvalve
    PRIVATE remote
    PRIVATE common
    PUBLIC ${LIB_Ws2_32}
    PUBLIC ${LIB_readline}
    PUBLIC ${LIB_dl}
    PUBLIC ${LIB_iconv}
    PUBLIC ${LIB_CoreFoundation}
)
if (FIREBIRD_BUILD_MODE STREQUAL "SERVER")
    add_dependencies_cc     (yvalve databases)
endif()
set_exported_symbols        (yvalve firebird)
set_output_directory_unix   (yvalve lib)
set_target_properties       (yvalve PROPERTIES OUTPUT_NAME fbclient5)
set_target_properties       (yvalve PROPERTIES EXPORT_NAME fbclient)

# Add interface include directories for downstream consumers
target_include_directories(yvalve PUBLIC
    $<BUILD_INTERFACE:${CMAKE_SOURCE_DIR}/src/include>
    $<INSTALL_INTERFACE:include>
)

########################################
# INSTALL RULES (client-only)
########################################

# Install the fbclient library
# ship the linked ported zlib beside fbclient, where the Windows loader
# finds it; on unix the zlib-ng port's own lib directory is the only copy
if (WIN32)
    install(FILES $<TARGET_FILE:ZLIB::ZLIB> DESTINATION bin)
endif()

install(TARGETS yvalve
    EXPORT Firebird5Targets
    LIBRARY DESTINATION lib
    ARCHIVE DESTINATION lib
    RUNTIME DESTINATION bin
)

# Install public headers
install(DIRECTORY ${CMAKE_SOURCE_DIR}/src/include/firebird/
    DESTINATION include/firebird
    FILES_MATCHING PATTERN "*.h"
)

# Install runtime configuration (always, even in CLIENT mode)
install(FILES ${CMAKE_SOURCE_DIR}/builds/install/misc/firebird.conf
    DESTINATION share
)

# Install firebird.msg (error messages) - required for readable error messages
# Install to prefix root where the library expects it
install(FILES ${CMAKE_SOURCE_DIR}/share/firebird.msg
    DESTINATION .
)

# Install export targets file
install(EXPORT Firebird5Targets
    FILE Firebird5Targets.cmake
    NAMESPACE Firebird5::
    DESTINATION lib/cmake/Firebird5
)

# Package configuration
include(CMakePackageConfigHelpers)

write_basic_package_version_file(
    "${CMAKE_CURRENT_BINARY_DIR}/Firebird5ConfigVersion.cmake"
    VERSION 5.0.0
    COMPATIBILITY SameMajorVersion
)

configure_package_config_file(
    "${CMAKE_SOURCE_DIR}/Firebird5Config.cmake.in"
    "${CMAKE_CURRENT_BINARY_DIR}/Firebird5Config.cmake"
    INSTALL_DESTINATION lib/cmake/Firebird5
)

install(FILES
    "${CMAKE_CURRENT_BINARY_DIR}/Firebird5Config.cmake"
    "${CMAKE_CURRENT_BINARY_DIR}/Firebird5ConfigVersion.cmake"
    DESTINATION lib/cmake/Firebird5
)


if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
########################################
# SHARED LIBRARY boot_engine
########################################

file(GLOB engine_src
    "dsql/*.cpp"
    "jrd/*.cpp"
    "jrd/extds/*.cpp"
    "jrd/optimizer/*.cpp"
    "jrd/recsrc/*.cpp"
    "jrd/replication/*.cpp"
    "jrd/trace/*.cpp"
    "jrd/os/${OS_DIR}/*.cpp"
)
# ibinitdll.cpp is yvalve's DllMain; it is compiled into yvalve only
list(REMOVE_ITEM engine_src ${CMAKE_CURRENT_SOURCE_DIR}/jrd/os/win32/ibinitdll.cpp)
set(engine_src ${engine_src}
    lock/lock.cpp
    utilities/gsec/gsec.cpp
    utilities/gstat/ppg.cpp
    utilities/nbackup/nbackup.cpp
    # parse - uses PARSER_CPP_FILE set earlier (pregenerated on Windows, generated on Unix)
    ${PARSER_CPP_FILE}
)
add_src_apple(engine_src
    jrd/os/posix/unix.cpp
)
set(engine_generated_src
    dsql/DdlNodes.epp
    dsql/metd.epp
    dsql/PackageNodes.epp
    jrd/dfw.epp
    jrd/dpm.epp
    jrd/dyn_util.epp
    jrd/fun.epp
    jrd/Function.epp
    jrd/grant.epp
    jrd/ini.epp
    jrd/met.epp
    jrd/scl.epp
    utilities/gstat/dba.epp
)
add_epp_suffix(engine_generated_src boot)
add_epp_suffix(engine_generated_src master)

file(GLOB_RECURSE engine_include "dsql/*.h" "jrd/*.h" include/gen/iberror.h)

add_library                 (engine_common ${engine_src} ${engine_include} ${parse_src})
add_dependencies_cc         (engine_common parse UpdateCloopInterfaces)
# Link to cds-s to get CDS_BUILD_STATIC_LIB definition (disables __declspec(dllimport) on Windows)
if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    target_link_libraries   (engine_common cds-s)
endif()

if (NOT CMAKE_CROSSCOMPILING)

# CDS is built from extern/libcds - use static lib to avoid DLL export issues on Windows
set(LIB_cds cds-s)

add_library                 (boot_engine SHARED ${engine_generated_src_boot} ${VERSION_RC})
target_link_libraries       (boot_engine engine_common boot_alice boot_burp common boot_yvalve ${LIB_cds} libtomcrypt libtommath)
set_output_directory        (boot_engine plugins CURRENT_DIR)
set_exported_symbols        (boot_engine fbplugin)
copy_and_rename_lib         (boot_engine Engine13)
project_group               (boot_engine Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)


########################################
# SHARED LIBRARY engine
########################################

add_library                 (engine SHARED ${engine_generated_src_master} ${VERSION_RC})
target_link_libraries       (engine engine_common alice burp common yvalve ${LIB_cds} libtomcrypt libtommath)
set_target_properties       (engine PROPERTIES OUTPUT_NAME Engine13)
set_output_directory        (engine plugins)
set_exported_symbols        (engine fbplugin)
if (TARGET check)
    add_dependencies(engine check)
endif()


###############################################################################
# SHARED LIBRARY intl
###############################################################################

file(GLOB intl_src "intl/*.cpp" "intl/*.h")

add_library                 (intl SHARED ${intl_src} ${VERSION_RC})
target_link_libraries       (intl common yvalve ${ICU_LIBRARIES})
set_target_properties       (intl PROPERTIES OUTPUT_NAME fbintl)
set_output_directory        (intl intl)
if (UNIX)
    # Export only the LD_* entry points, as the make build does. Without the version script the
    # library also exports its global operator new/delete; the process then binds its deletes to
    # another module's allocator, which frees engine pool blocks with the wrong allocator.
    set_exported_symbols    (intl fbintl)
endif()


########################################
# SHARED LIBRARY ib_util
########################################

add_library                 (ib_util SHARED extlib/ib_util.cpp ${VERSION_RC})
set_exported_symbols        (ib_util ib_util)
set_output_directory_unix   (ib_util lib)


########################################
# SHARED LIBRARY legacy_usermanager
########################################

set(legacy_usermanager_generated_src
    auth/SecurityDatabase/LegacyManagement.epp
)
add_epp_suffix(legacy_usermanager_generated_src master)

add_library                 (legacy_usermanager SHARED ${legacy_usermanager_generated_src_master} auth/SecurityDatabase/LegacyManagement.h ${VERSION_RC})
target_link_libraries       (legacy_usermanager common yvalve)
set_target_properties       (legacy_usermanager PROPERTIES OUTPUT_NAME Legacy_UserManager)
set_output_directory        (legacy_usermanager plugins)
set_exported_symbols        (legacy_usermanager fbplugin)


########################################
# SHARED LIBRARY udr_engine
########################################

set(udr_engine_src
    plugins/udr_engine/UdrEngine.cpp
)
add_library                 (udr_engine SHARED ${udr_engine_src} ${VERSION_RC})
target_link_libraries       (udr_engine common yvalve)
set_output_directory        (udr_engine plugins)
set_exported_symbols        (udr_engine fbplugin)


########################################
# SHARED LIBRARY srp
########################################

add_library                 (srp SHARED auth/SecureRemotePassword/manage/SrpManagement.cpp ${VERSION_RC})
target_link_libraries       (srp remote common yvalve)
set_target_properties       (srp PROPERTIES OUTPUT_NAME Srp)
set_output_directory        (srp plugins)
set_exported_symbols        (srp fbplugin)


########################################
# SHARED LIBRARY legacy_auth
########################################

add_library                 (legacy_auth SHARED auth/SecurityDatabase/LegacyServer.cpp ${VERSION_RC})
target_link_libraries       (legacy_auth remote common yvalve)
set_target_properties       (legacy_auth PROPERTIES OUTPUT_NAME Legacy_Auth)
set_output_directory        (legacy_auth plugins)
set_exported_symbols        (legacy_auth fbplugin)

########################################
# INSTALL RULES (embedded/server components)
########################################

# Core engine plugin
install(TARGETS engine
    LIBRARY DESTINATION lib/firebird/plugins
    RUNTIME DESTINATION plugins
)

# International support: Firebird looks for <root>/intl
install(TARGETS intl
    LIBRARY DESTINATION lib/firebird/intl
    RUNTIME DESTINATION intl
)
if (WIN32)
    install(FILES ${CMAKE_SOURCE_DIR}/builds/install/misc/fbintl.conf DESTINATION intl)
else()
    install(FILES ${CMAKE_SOURCE_DIR}/builds/install/misc/fbintl.conf DESTINATION lib/firebird/intl)
endif()

# Utility library
install(TARGETS ib_util
    LIBRARY DESTINATION lib/firebird
    RUNTIME DESTINATION bin
)

# Authentication plugins
install(TARGETS srp legacy_auth legacy_usermanager
    LIBRARY DESTINATION lib/firebird/plugins
    RUNTIME DESTINATION plugins
)

# UDR engine
install(TARGETS udr_engine
    LIBRARY DESTINATION lib/firebird/plugins
    RUNTIME DESTINATION plugins
)

# Configuration files
install(FILES
    ${CMAKE_SOURCE_DIR}/builds/install/misc/firebird.conf
    DESTINATION etc/firebird
)

# Embedded root: firebird.conf beside bin/ makes the Windows client take the
# install prefix as its root (config_root.cpp); binreloc does the same on unix
install(FILES
    ${CMAKE_SOURCE_DIR}/builds/install/misc/firebird.conf
    ${CMAKE_SOURCE_DIR}/builds/install/misc/plugins.conf
    ${CMAKE_SOURCE_DIR}/builds/install/misc/databases.conf
    DESTINATION .
)
install(FILES
    ${CMAKE_SOURCE_DIR}/builds/install/misc/IPLicense.txt
    ${CMAKE_SOURCE_DIR}/builds/install/misc/IDPLicense.txt
    DESTINATION licenses
)

# Time zone data: the engine reads <root>/tzdata (TimeZoneUtil.cpp)
file(ARCHIVE_EXTRACT
    INPUT ${CMAKE_SOURCE_DIR}/extern/icu/tzdata/le.zip
    DESTINATION ${CMAKE_BINARY_DIR}/tzdata
)
install(DIRECTORY ${CMAKE_BINARY_DIR}/tzdata/ DESTINATION tzdata)

# ICU DLLs for Windows
if (WIN32)
    if (CMAKE_CROSSCOMPILING)
        # make_icu.bat unzips this on Windows; do it here for the cross build
        if (NOT EXISTS ${CMAKE_BINARY_DIR}/extern/icu/x64/Release/bin/icuuc${ICU_VERSION}.dll)
            file(ARCHIVE_EXTRACT
                INPUT ${CMAKE_SOURCE_DIR}/extern/icu/icu_windows.zip
                DESTINATION ${CMAKE_BINARY_DIR}/extern/icu
            )
        endif()
        file(GLOB ICU_DLLS "${CMAKE_BINARY_DIR}/extern/icu/x64/Release/bin/*.dll")
    else()
        file(GLOB ICU_DLLS "${CMAKE_SOURCE_DIR}/extern/icu/bin64/*.dll")
    endif()
    install(FILES ${ICU_DLLS} DESTINATION bin)

    # ICU data: icudt*.dll is a stub, the data is icudt<ver>l.dat, which
    # unicode_util.cpp looks for beside the ICU DLLs
    if (NOT EXISTS ${CMAKE_BINARY_DIR}/extern/icu/data)
        file(ARCHIVE_EXTRACT
            INPUT ${CMAKE_SOURCE_DIR}/extern/icu/icudt.zip
            DESTINATION ${CMAKE_BINARY_DIR}/extern/icu/data
        )
    endif()
    file(GLOB ICU_DATA_FILES "${CMAKE_BINARY_DIR}/extern/icu/data/icudt*l.dat")
    if (NOT ICU_DATA_FILES)
        message(FATAL_ERROR "icudt.zip holds no icudt*l.dat")
    endif()
    install(FILES ${ICU_DATA_FILES} DESTINATION bin)
endif()

# Create symlinks so Firebird finds plugins at ${FIREBIRD}/plugins/
# (plugins are installed to lib/firebird/plugins/ but FIREBIRD points to install prefix)
if (UNIX)
    install(CODE "
        execute_process(
            COMMAND \${CMAKE_COMMAND} -E create_symlink
                lib/firebird/plugins
                \${CMAKE_INSTALL_PREFIX}/plugins
        )
        execute_process(
            COMMAND \${CMAKE_COMMAND} -E create_symlink
                lib/firebird/intl
                \${CMAKE_INSTALL_PREFIX}/intl
        )
    ")
endif()

endif() # if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT") - engine and plugins

if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
################################################################################
#
# EXECUTABLES
#
################################################################################

########################################
# EXECUTABLE gpre_boot
########################################

set(gpre_boot_src
    gpre/boot/gpre_meta_boot.cpp
    yvalve/gds.cpp
)

if (NOT CMAKE_CROSSCOMPILING)

add_executable              (gpre_boot ${gpre_boot_src} ${VERSION_RC})
target_link_libraries       (gpre_boot gpre_common common ${LIB_iconv} ${LIB_Ws2_32} ${LIB_dl})
set_output_directory        (gpre_boot . CURRENT_DIR)
project_group               (gpre_boot Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)


########################################
# EXECUTABLE boot_gpre
########################################

set(gpre_generated_src
    gpre/std/gpre_meta.epp
)
add_epp_suffix(gpre_generated_src boot)
add_epp_suffix(gpre_generated_src master)

if (NOT CMAKE_CROSSCOMPILING)

add_executable              (boot_gpre ${gpre_generated_src_boot} ${VERSION_RC})
target_link_libraries       (boot_gpre gpre_common common boot_yvalve)
set_output_directory        (boot_gpre . CURRENT_DIR)
project_group               (boot_gpre Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)


########################################
# EXECUTABLE gpre
########################################

add_executable              (gpre ${gpre_generated_src_master} ${VERSION_RC})
target_link_libraries       (gpre gpre_common common yvalve)


########################################
# EXECUTABLE build_msg (SERVER mode only - needs msgs/build_file.epp which doesn't exist in source)
########################################

if (FIREBIRD_BUILD_MODE STREQUAL "SERVER")

set(build_msg_generated_src
    msgs/build_file.epp
)
add_epp_suffix(build_msg_generated_src master)

if (NOT CMAKE_CROSSCOMPILING)

add_executable              (build_msg ${build_msg_generated_src_master} ${VERSION_RC})
target_link_libraries       (build_msg boot_yvalve)
set_output_directory        (build_msg . CURRENT_DIR)
project_group               (build_msg Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)

endif() # if (FIREBIRD_BUILD_MODE STREQUAL "SERVER") - build_msg


########################################
# EXECUTABLE codes (SERVER mode only - needs misc/codes.epp which doesn't exist in source)
########################################

if (FIREBIRD_BUILD_MODE STREQUAL "SERVER")

set(codes_generated_src
    misc/codes.epp
)
add_epp_suffix(codes_generated_src master)

if (NOT CMAKE_CROSSCOMPILING)

add_executable              (codes ${codes_generated_src_master} ${VERSION_RC})
target_link_libraries       (codes boot_yvalve)
set_output_directory        (codes . CURRENT_DIR)
project_group               (codes Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)

endif() # if (FIREBIRD_BUILD_MODE STREQUAL "SERVER") - codes


########################################
# EXECUTABLE gstat
########################################

set(gstat_src
    jrd/btn.cpp
    jrd/ods.cpp
    utilities/gstat/main/gstatMain.cpp
    utilities/gstat/ppg.cpp
)
set(gstat_generated_src
    utilities/gstat/dba.epp
)
add_epp_suffix(gstat_generated_src master)

add_executable              (gstat ${gstat_src} ${gstat_generated_src_master} ${VERSION_RC})
target_link_libraries       (gstat common yvalve)
add_dependencies_cc         (gstat engine)


########################################
# EXECUTABLE fb_lock_print
########################################

add_executable              (fb_lock_print lock/print.cpp ${VERSION_RC})
target_link_libraries       (fb_lock_print common yvalve)


########################################
# EXECUTABLE fbguard
########################################

add_src_win32(fbguard_src
    iscguard/cntl_guard.cpp
    iscguard/iscguard.cpp
    remote/server/os/win32/chop.cpp

    iscguard/iscguard.rc
)
add_src_unix(fbguard_src
    utilities/guard/guard.cpp
    utilities/guard/util.cpp
)

add_executable              (fbguard WIN32 ${fbguard_src})
target_link_libraries       (fbguard common yvalve ${LIB_comctl32} ${LIB_version})


########################################
# EXECUTABLE fbtracemgr
########################################

set(fbtracemgr_src
    jrd/trace/TraceCmdLine.cpp
    utilities/fbtracemgr/traceMgrMain.cpp
)

add_executable              (fbtracemgr ${fbtracemgr_src} ${VERSION_RC})
target_link_libraries       (fbtracemgr common yvalve)


########################################
# EXECUTABLE boot_gfix
########################################

if (NOT CMAKE_CROSSCOMPILING)

add_executable              (boot_gfix alice/main/aliceMain.cpp ${VERSION_RC})
target_link_libraries       (boot_gfix boot_alice common boot_yvalve)
set_output_directory        (boot_gfix . CURRENT_DIR)
project_group               (boot_gfix Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)


########################################
# EXECUTABLE gfix
########################################

add_executable              (gfix alice/main/aliceMain.cpp ${VERSION_RC})
target_link_libraries       (gfix alice common yvalve)


########################################
# EXECUTABLE boot_gbak
########################################

file(GLOB gbak_include "burp/*.h")

if (NOT CMAKE_CROSSCOMPILING)

add_executable              (boot_gbak burp/main/burpMain.cpp ${gbak_include} ${VERSION_RC})
target_link_libraries       (boot_gbak boot_burp common boot_yvalve)
set_output_directory        (boot_gbak . CURRENT_DIR)
project_group               (boot_gbak Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)


########################################
# EXECUTABLE gbak
########################################

add_executable              (gbak burp/main/burpMain.cpp ${gbak_include} ${VERSION_RC})
target_link_libraries       (gbak burp common yvalve)


########################################
# EXECUTABLE gsplit
########################################

add_executable              (gsplit burp/split/spit.cpp burp/split/spit.h ${VERSION_RC})
target_link_libraries       (gsplit burp common yvalve)


########################################
# EXECUTABLE boot_isql
########################################

file(GLOB isql_src "isql/*.cpp" "isql/*.h")

set(isql_generated_src
    isql/extract.epp
    isql/isql.epp
    isql/show.epp
)
add_epp_suffix(isql_generated_src boot)
add_epp_suffix(isql_generated_src master)

if (NOT CMAKE_CROSSCOMPILING)

add_executable              (boot_isql ${isql_src} ${isql_generated_src_boot} ${VERSION_RC})
target_link_libraries       (boot_isql common boot_yvalve)
set_output_directory        (boot_isql . CURRENT_DIR)
project_group               (boot_isql Boot)

endif() # if (NOT CMAKE_CROSSCOMPILING)

if (WIN32 AND NOT CMAKE_CROSSCOMPILING)
    add_custom_command(
        TARGET boot_isql
        POST_BUILD
        #
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/icudt${ICU_VERSION}l.dat ${output_dir}/icudt${ICU_VERSION}l.dat
        #
        # one copy to boot directory
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/icudt${ICU_VERSION}l.dat $<TARGET_FILE_DIR:boot_isql>/icudt${ICU_VERSION}l.dat
    )

    string(FIND "${CMAKE_EXE_LINKER_FLAGS}" "/machine:x64" arch)
    if (NOT ${arch} EQUAL -1)
        set(arch "x64")
    else()
        set(arch "Win32")
    endif()
    add_custom_command(
        TARGET boot_isql
        POST_BUILD
        # icu - use lowercase 'release' to match upstream zip structure
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/${arch}/release/bin/icudt${ICU_VERSION}.dll ${output_dir}/icudt${ICU_VERSION}.dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/${arch}/release/bin/icuin${ICU_VERSION}.dll ${output_dir}/icuin${ICU_VERSION}.dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/${arch}/release/bin/icuuc${ICU_VERSION}.dll ${output_dir}/icuuc${ICU_VERSION}.dll
        # zlib - use ported zlib, no DLL copy needed
        #
        # one copy to boot directory
        # icu
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/${arch}/release/bin/icudt${ICU_VERSION}.dll $<TARGET_FILE_DIR:boot_isql>/icudt${ICU_VERSION}.dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/${arch}/release/bin/icuin${ICU_VERSION}.dll $<TARGET_FILE_DIR:boot_isql>/icuin${ICU_VERSION}.dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/${arch}/release/bin/icuuc${ICU_VERSION}.dll $<TARGET_FILE_DIR:boot_isql>/icuuc${ICU_VERSION}.dll
    )
endif()


########################################
# EXECUTABLE isql
########################################

add_executable              (isql ${isql_src} ${isql_generated_src_master} ${VERSION_RC})
target_link_libraries       (isql common yvalve)

if (WIN32 AND CMAKE_CROSSCOMPILING)
    # cross build: no boot_isql, so copy ICU next to isql
    string(FIND "${CMAKE_EXE_LINKER_FLAGS}" "/machine:x64" arch)
    if (NOT ${arch} EQUAL -1)
        set(arch "x64")
    else()
        set(arch "Win32")
    endif()
    # make_icu.bat unzips this on Windows; do it here for the cross build
    set(icu_cross_dir ${CMAKE_BINARY_DIR}/extern/icu)
    if (NOT EXISTS ${icu_cross_dir}/${arch}/Release/bin/icuuc${ICU_VERSION}.dll)
        file(ARCHIVE_EXTRACT
            INPUT ${CMAKE_SOURCE_DIR}/extern/icu/icu_windows.zip
            DESTINATION ${icu_cross_dir}
        )
    endif()
    add_custom_command(
        TARGET isql
        POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/extern/icu/icudt${ICU_VERSION}l.dat ${output_dir}/icudt${ICU_VERSION}l.dat
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${icu_cross_dir}/${arch}/Release/bin/icudt${ICU_VERSION}.dll ${output_dir}/icudt${ICU_VERSION}.dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${icu_cross_dir}/${arch}/Release/bin/icuin${ICU_VERSION}.dll ${output_dir}/icuin${ICU_VERSION}.dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${icu_cross_dir}/${arch}/Release/bin/icuuc${ICU_VERSION}.dll ${output_dir}/icuuc${ICU_VERSION}.dll
    )
endif()

endif() # if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT") - executables

################################################################################
#
# subdirectories
#
################################################################################

add_subdirectory("remote")
if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    add_subdirectory("gpre")
    add_subdirectory("utilities")
endif()

###############################################################################
#
# copy files to output dir
#
###############################################################################

add_custom_target(copy_files
    #ALL # uncomment this to copy files every build
    # databases
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${boot_dir}/security.fdb ${output_dir}/security5.fdb
    # configs, text files
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/misc/firebird.conf ${output_dir}/firebird.conf
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/misc/databases.conf ${output_dir}/databases.conf
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/misc/fbintl.conf ${output_dir}/intl/fbintl.conf
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/misc/plugins.conf ${output_dir}/plugins.conf
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/misc/IPLicense.txt ${output_dir}/IPLicense.txt
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/misc/IDPLicense.txt ${output_dir}/IDPLicense.txt
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/src/utilities/ntrace/fbtrace.conf ${output_dir}/fbtrace.conf
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/src/plugins/udr_engine/udr_engine.conf ${output_dir}/plugins/udr_engine.conf
    # docs
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/CHANGELOG.md ${output_dir}/doc/CHANGELOG.md
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/README.md ${output_dir}/doc/README.md
    # examples
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/api ${output_dir}/examples/api
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/dbcrypt ${output_dir}/examples/dbcrypt
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/examples/empbuild/employe2.sql ${output_dir}/examples/empbuild/employe2.sql
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${NATIVE_BUILD_DIR}/examples/employe2.fdb ${output_dir}/examples/empbuild/employee.fdb
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/include ${output_dir}/examples/include
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/interfaces ${output_dir}/examples/interfaces
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/package ${output_dir}/examples/package
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/stat ${output_dir}/examples/stat
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/udf ${output_dir}/examples/udf
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/udr ${output_dir}/examples/udr
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/stat ${output_dir}/examples/stat
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/examples/functions.c ${output_dir}/examples/functions.c
    # headers
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/src/include/gen/iberror.h ${output_dir}/include/iberror.h
)
if (NOT FIREBIRD_BUILD_MODE STREQUAL "CLIENT")
    add_dependencies_cc     (copy_files databases)
endif()
# employee_db creates employe2.fdb which copy_files copies to employee.fdb
# Skip for Windows Debug builds (no empbuild due to ASAN DLL issues)
string(TOUPPER "${CMAKE_BUILD_TYPE}" _BUILD_TYPE_UPPER)
if (NOT (WIN32 AND _BUILD_TYPE_UPPER STREQUAL "DEBUG"))
    add_dependencies_cc         (copy_files employee_db)
endif()
if (FIREBIRD_BUILD_MODE STREQUAL "SERVER")
    add_dependencies_unix_cc(copy_files makeHeader)
endif()
project_group(copy_files "Custom build steps")

# headers
file(GLOB files "${CMAKE_SOURCE_DIR}/src/include/firebird/*.h")
foreach(F ${files})
    get_filename_component(name ${F} NAME)
    add_custom_command(TARGET copy_files POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${F} ${output_dir}/include/firebird/${name})
endforeach()

# docs
file(GLOB files "${CMAKE_SOURCE_DIR}/doc/README.*")
foreach(F ${files})
    get_filename_component(name ${F} NAME)
    add_custom_command(TARGET copy_files POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${F} ${output_dir}/doc/${name})
endforeach()

file(GLOB files "${CMAKE_SOURCE_DIR}/doc/sql.extensions/README.*")
foreach(F ${files})
    get_filename_component(name ${F} NAME)
    add_custom_command(TARGET copy_files POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${F} ${output_dir}/doc/sql.extensions/${name})
endforeach()

if (WIN32)
    set(fbclient_lib_src $<CONFIG>/fbclient5.lib)
    set(fbclient_lib_dst fbclient5_ms.lib)
    set( ib_util_lib_src $<CONFIG>/ib_util.lib)
    set( ib_util_lib_dst ib_util_ms.lib)
    if (MINGW)
        set(fbclient_lib_src libfbclient5.dll.a)
        set(fbclient_lib_dst libfbclient5.dll.a)
        set( ib_util_lib_src libib_util.dll.a)
        set( ib_util_lib_dst libib_util.dll.a)
    endif()
    add_custom_command(
        TARGET copy_files
        POST_BUILD
        # lib
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${fbclient_lib_src} ${output_dir}/lib/${fbclient_lib_dst}
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${ib_util_lib_src} ${output_dir}/lib/${ib_util_lib_dst}
        # installers
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/arch-specific/win32/install_service.bat ${output_dir}/install_service.bat
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/builds/install/arch-specific/win32/uninstall_service.bat ${output_dir}/uninstall_service.bat
        # examples
        COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/build_unix ${output_dir}/examples/build_unix
        COMMAND ${CMAKE_COMMAND} -E copy_directory ${CMAKE_SOURCE_DIR}/examples/build_win32 ${output_dir}/examples/build_win32
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/examples/readme ${output_dir}/examples/readme.txt
        # headers
        COMMAND echo "#pragma message(\"Non-production version of ibase.h.\")" > ${output_dir}/include/ibase.tmp
        COMMAND echo "#pragma message(\"Using raw, unprocessed concatenation of header files.\")" >> ${output_dir}/include/ibase.tmp
    )
    set(files
        ${CMAKE_SOURCE_DIR}/src/misc/ibase_header.txt
        ${CMAKE_SOURCE_DIR}/src/include/types_pub.h
        ${CMAKE_SOURCE_DIR}/src/common/dsc_pub.h
        ${CMAKE_SOURCE_DIR}/src/dsql/sqlda_pub.h
        ${CMAKE_SOURCE_DIR}/src/jrd/ibase.h
        ${CMAKE_SOURCE_DIR}/src/jrd/inf_pub.h
        ${CMAKE_SOURCE_DIR}/src/include/consts_pub.h
        ${CMAKE_SOURCE_DIR}/src/jrd/blr.h
        ${CMAKE_SOURCE_DIR}/src/include/gen/iberror.h
    )
    foreach(F ${files})
        string(REPLACE "/" "\\" f ${F})
        add_custom_command(TARGET copy_files POST_BUILD
            COMMAND type ${f} >> ${output_dir}/include/ibase.tmp)
    endforeach()
    add_custom_command(
        TARGET copy_files
        POST_BUILD
        COMMAND sed -f ${CMAKE_SOURCE_DIR}/src/misc/headers.sed < ${output_dir}/include/ibase.tmp > ${output_dir}/include/ibase.h
        COMMAND ${CMAKE_COMMAND} -E remove ${output_dir}/include/ibase.tmp
    )
endif()


if (UNIX)
    add_custom_command(TARGET copy_files POST_BUILD
        # examples
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${CMAKE_SOURCE_DIR}/examples/readme ${output_dir}/examples/README
    )

    if (NOT CMAKE_CROSSCOMPILING AND FIREBIRD_BUILD_MODE STREQUAL "SERVER")

    add_executable          (makeHeader misc/makeHeader.cpp)
    set_output_directory    (makeHeader . CURRENT_DIR)
    set(files
        ${CMAKE_SOURCE_DIR}/src/include/types_pub.h
        ${CMAKE_SOURCE_DIR}/src/include/consts_pub.h
        ${CMAKE_SOURCE_DIR}/src/dsql/sqlda_pub.h
        ${CMAKE_SOURCE_DIR}/src/common/dsc_pub.h
        ${CMAKE_SOURCE_DIR}/src/jrd/ibase.h
        ${CMAKE_SOURCE_DIR}/src/jrd/inf_pub.h
        ${CMAKE_SOURCE_DIR}/src/jrd/blr.h
        ${CMAKE_SOURCE_DIR}/src/include/gen/iberror.h
    )
    foreach(F ${files})
        get_filename_component(name ${F} NAME)
        add_custom_command(TARGET copy_files POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different ${F} ${name})
    endforeach()
    add_custom_command(TARGET copy_files POST_BUILD
        # include
        COMMAND makeHeader < ibase.h > ${output_dir}/include/ibase.h
    )

    endif() # if (NOT CMAKE_CROSSCOMPILING AND FIREBIRD_BUILD_MODE STREQUAL "SERVER")
endif()


################################################################################
