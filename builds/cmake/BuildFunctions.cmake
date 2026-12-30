################################################################################
#
# macros and functions
#
################################################################################

if (APPLE AND NOT CMAKE_CROSSCOMPILING)
    set(FB_HOST_LIBRARY_PATH_VARIABLE DYLD_LIBRARY_PATH)
else()
    set(FB_HOST_LIBRARY_PATH_VARIABLE LD_LIBRARY_PATH)
endif()

########################################
# FUNCTION set_output_directory
########################################
function(set_output_directory target dir)
    set(out ${output_dir})
    get_property(is_multi_config GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
    if (is_multi_config) # multiconfiguration builds (MSVC, Xcode, Ninja Multi-Config)
        set(out ${CMAKE_RUNTIME_OUTPUT_DIRECTORY})
    endif()
    if ("${ARGV2}" STREQUAL "CURRENT_DIR")
        set(out .)
        if (UNIX AND "${dir}" STREQUAL ".")
            set(dir bin)
        endif()
    endif()
    if (is_multi_config)
        foreach(conf ${CMAKE_CONFIGURATION_TYPES})
            string(TOUPPER ${conf} conf2)
            set_target_properties(${target} PROPERTIES LIBRARY_OUTPUT_DIRECTORY_${conf2} ${out}/${conf}/${dir})
            set_target_properties(${target} PROPERTIES RUNTIME_OUTPUT_DIRECTORY_${conf2} ${out}/${conf}/${dir})
        endforeach()
    else() # single configuration
        add_custom_command(TARGET ${target} PRE_BUILD COMMAND ${CMAKE_COMMAND} -E make_directory ${out}/${dir})
        set_target_properties(${target} PROPERTIES LIBRARY_OUTPUT_DIRECTORY ${out}/${dir})
        set_target_properties(${target} PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${out}/${dir})
    endif()
endfunction(set_output_directory)

########################################
# FUNCTION set_output_directory_unix
########################################
function(set_output_directory_unix target dir)
    if (UNIX)
        set_output_directory(${target} ${dir} ${ARGN})
    endif()
endfunction(set_output_directory_unix)

########################################
# FUNCTION set_exported_symbols
########################################
if (WIN32)
    function(set_exported_symbols target filename)
        set(def_file ${filename}.def)
        if ("${filename}" STREQUAL "empty")
            set(def_file)
        elseif("${filename}" STREQUAL "fbplugin")
            set(def_file "plugin.def")
        endif()
        if (NOT "${def_file}" STREQUAL "")
            if (MSVC)
                set_target_properties(${target} PROPERTIES LINK_FLAGS "/DEF:\"${CMAKE_SOURCE_DIR}/builds/win32/defs/${def_file}\"")
            endif()
            if (MINGW)
                #set_target_properties(${target} PROPERTIES LINK_FLAGS "-Wl,${CMAKE_SOURCE_DIR}/builds/win32/defs/${def_file}")
            endif()
        endif()
    endfunction(set_exported_symbols)
endif()

if (UNIX)
    function(set_exported_symbols target filename)
        set(def_file ${filename}.vers)
        if ("${filename}" STREQUAL "ib_udf")
            set(def_file)
        endif()
        if (NOT "${def_file}" STREQUAL "")
            set(wl_option "--version-script")
            if (APPLE)
                set(wl_option "-exported_symbols_list")
            endif()
            set_target_properties(${target} PROPERTIES LINK_FLAGS -Wl,${wl_option},${CMAKE_BINARY_DIR}/builds/posix/${def_file})
        endif()
    endfunction(set_exported_symbols)
endif(UNIX)


########################################
# FUNCTION epp_process
########################################
# Usage: epp_process(type files gpre_target [extra_args...])
# type: "boot" or "master"
# files: variable name containing list of .epp files
# gpre_target: CMake target name (gpre_boot or boot_gpre)
# extra_args: additional arguments to pass to gpre
function(epp_process type files gpre_target)
    set(epp_suffix ".${type}.cpp")
    # Get extra args after the required parameters
    set(extra_args ${ARGN})

    # Environment for master phase (boot_gpre needs FIREBIRD for database access)
    # Boot phase (gpre_boot) doesn't need environment - it's a standalone preprocessor
    # Note: boot_dir already includes $<CONFIG> for multi-config generators
    set(master_dependencies databases msg_fdb)
    if (CMAKE_CROSSCOMPILING)
        # boot_gpre and its libraries run on Linux even for a Windows target.
        set(boot_dir "${native_boot}")
        set(master_dependencies ${native_databases})
        set(MASTER_ENV_CMD ${CMAKE_COMMAND} -E env "FIREBIRD=${boot_dir}" "FIREBIRD_LOCK=${FB_LOCK_DIR}"
            "LD_LIBRARY_PATH=${boot_dir}/lib:${native_prefix}/zlib-ng/lib")
    elseif (WIN32)
        # No PATH needed - Windows finds DLLs in same directory as EXE
        set(MASTER_ENV_CMD ${CMAKE_COMMAND} -E env "FIREBIRD=${boot_dir}" "ASAN_OPTIONS=detect_leaks=0")
    else()
        set(MASTER_ENV_CMD ${CMAKE_COMMAND} -E env "FIREBIRD=${boot_dir}" "FIREBIRD_LOCK=${FB_LOCK_DIR}" "ASAN_OPTIONS=detect_leaks=0")
        set(MASTER_ENV_CMD ${MASTER_ENV_CMD} "PATH=${boot_dir}/bin:$ENV{PATH}" "${FB_HOST_LIBRARY_PATH_VARIABLE}=${boot_dir}/lib:${boot_dir}:$<TARGET_FILE_DIR:ZLIB::ZLIB>")
    endif()

    foreach(F ${${files}})
        set(in  ${CMAKE_CURRENT_SOURCE_DIR}/${F})
        set(out ${CMAKE_CURRENT_BINARY_DIR}/${F}${epp_suffix})

        get_filename_component(dir ${out} PATH)

        if ("${type}" STREQUAL "boot")
            # gpre_boot is a standalone preprocessor - no environment needed
            # On Windows, DLLs in the same directory as EXE are found automatically
            # On Unix, we still need LD_LIBRARY_PATH for shared library loading
            if (WIN32)
                add_custom_command(
                    OUTPUT ${out}
                    DEPENDS ${gpre_target} ${in}
                    COMMENT "Calling GPRE boot for ${F}"
                    COMMAND ${CMAKE_COMMAND} -E make_directory ${dir}
                    COMMAND $<TARGET_FILE:${gpre_target}> ${extra_args} ${in} ${out}
                )
            else()
                add_custom_command(
                    OUTPUT ${out}
                    DEPENDS ${gpre_target} ${in}
                    COMMENT "Calling GPRE boot for ${F}"
                    COMMAND ${CMAKE_COMMAND} -E make_directory ${dir}
                    COMMAND ${CMAKE_COMMAND} -E env "${FB_HOST_LIBRARY_PATH_VARIABLE}=$<TARGET_FILE_DIR:${gpre_target}>:${boot_dir}/lib:$<TARGET_FILE_DIR:ZLIB::ZLIB>" "ASAN_OPTIONS=detect_leaks=0"
                            $<TARGET_FILE:${gpre_target}> ${extra_args} ${in} ${out}
                )
            endif()
        elseif ("${type}" STREQUAL "master")
            get_filename_component(file ${out} NAME)
            set(dir ${dir}/${file}.d)
            set(gpre_output "${out}")
            if (CMAKE_CROSSCOMPILING)
                # A tool or database change reruns GPRE for every source.
                # Preserve timestamps on unchanged C++ so Ninja can skip compilation.
                set(gpre_output "${dir}/${file}")
            endif()
            add_custom_command(
                OUTPUT ${out}
                DEPENDS ${master_dependencies} ${gpre_target} ${in}
                COMMENT "Calling GPRE master for ${F}"
                COMMAND ${CMAKE_COMMAND} -E make_directory ${dir}
                COMMAND ${CMAKE_COMMAND} -E copy_if_different ${boot_dir}/metadata.fdb ${dir}/yachts.lnk
                COMMAND ${CMAKE_COMMAND} -E copy_if_different ${boot_dir}/security.fdb ${dir}/security.fdb
                COMMAND ${CMAKE_COMMAND} -E copy_if_different ${boot_dir}/msg.fdb ${dir}/msg.fdb
                COMMAND ${MASTER_ENV_CMD} $<TARGET_FILE:${gpre_target}> ${extra_args} -b ${dir}/ ${in} ${gpre_output}
            )
            if (CMAKE_CROSSCOMPILING)
                # GPRE needs private writable databases only while it runs.
                add_custom_command(OUTPUT ${out} APPEND
                    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${gpre_output} ${out}
                    COMMAND ${CMAKE_COMMAND} -E rm -f
                        ${gpre_output} ${dir}/yachts.lnk ${dir}/security.fdb ${dir}/msg.fdb
                )
            endif()
        endif()
    endforeach()
endfunction(epp_process)

########################################
# FUNCTION add_epp_suffix
########################################
function(add_epp_suffix files suffix)
    foreach(F ${${files}})
        list(APPEND ${files}_${suffix} ${CMAKE_CURRENT_SOURCE_DIR}/${F})
        list(APPEND ${files}_${suffix} ${GENERATED_DIR}/${F}.${suffix}.cpp)
    endforeach()
    set_source_files_properties(${${files}_${suffix}} PROPERTIES GENERATED TRUE)
    set(${files}_${suffix} ${${files}_${suffix}} PARENT_SCOPE)
endfunction(add_epp_suffix)

########################################
# FUNCTION set_win32
########################################
function(set_win32 var)
    if (WIN32)
        set(${var} "${ARGN}" PARENT_SCOPE)
    endif()
endfunction(set_win32)

########################################
# FUNCTION set_unix
########################################
function(set_unix var)
    if (UNIX)
        set(${var} "${ARGN}" PARENT_SCOPE)
    endif()
endfunction(set_unix)

########################################
# FUNCTION set_apple
########################################
function(set_apple var)
    if (APPLE)
        set(${var} "${ARGN}" PARENT_SCOPE)
    endif()
endfunction(set_apple)

########################################
# FUNCTION add_src_win32
########################################
function(add_src_win32 var)
    if (WIN32)
        set(${var} ${${var}} ${ARGN} PARENT_SCOPE)
    endif()
endfunction(add_src_win32)

########################################
# FUNCTION add_src_unix
########################################
function(add_src_unix var)
    if (UNIX)
        set(${var} ${${var}} ${ARGN} PARENT_SCOPE)
    endif()
endfunction(add_src_unix)

########################################
# FUNCTION add_src_unix_not_apple
########################################
function(add_src_unix_not_apple var)
    if (UNIX AND NOT APPLE)
        set(${var} ${${var}} ${ARGN} PARENT_SCOPE)
    endif()
endfunction(add_src_unix_not_apple)

########################################
# FUNCTION add_src_apple
########################################
function(add_src_apple var)
    if (APPLE)
        set(${var} ${${var}} ${ARGN} PARENT_SCOPE)
    endif()
endfunction(add_src_apple)

########################################
# FUNCTION copy_and_rename_lib
########################################
function(copy_and_rename_lib target name)
    set(name2 $<TARGET_FILE_DIR:${target}>/${CMAKE_SHARED_LIBRARY_PREFIX}${name}${CMAKE_SHARED_LIBRARY_SUFFIX})
    add_custom_command(
        TARGET ${target}
        POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different $<TARGET_FILE:${target}> ${name2}
    )
endfunction(copy_and_rename_lib)

########################################
# FUNCTION project_group
########################################
function(project_group target name)
    set_target_properties(${target} PROPERTIES FOLDER ${name})
endfunction(project_group)

########################################
# FUNCTION set_generated_directory
########################################
function(set_generated_directory)
    if (NOT CMAKE_CROSSCOMPILING)
        set(GENERATED_DIR ${CMAKE_CURRENT_BINARY_DIR} PARENT_SCOPE)
    else()
        string(REPLACE "${CMAKE_BINARY_DIR}" "${NATIVE_BUILD_DIR}" GENERATED_DIR ${CMAKE_CURRENT_BINARY_DIR})
        set(GENERATED_DIR ${GENERATED_DIR} PARENT_SCOPE)
    endif()
endfunction(set_generated_directory)

########################################
# FUNCTION add_dependencies_cc (cross compile)
########################################
function(add_dependencies_cc target)
    if (NOT CMAKE_CROSSCOMPILING)
        add_dependencies(${target} ${ARGN})
    endif()
endfunction(add_dependencies_cc)

########################################
# FUNCTION add_dependencies_unix_cc (cross compile)
########################################
function(add_dependencies_unix_cc target)
    if (UNIX)
        add_dependencies_cc(${target} ${ARGN})
    endif()
endfunction(add_dependencies_unix_cc)

########################################
# FUNCTION crosscompile_prebuild_steps
########################################
function(crosscompile_prebuild_steps)
    if (CMAKE_CROSSCOMPILING)
        execute_process(COMMAND ${CMAKE_COMMAND} -E copy_if_different ${NATIVE_BUILD_DIR}/src/include/gen/parse.h ${CMAKE_BINARY_DIR}/src/include/gen/parse.h)
    endif()
endfunction(crosscompile_prebuild_steps)

################################################################################
