cmake_minimum_required(VERSION 3.25)
set(CMAKE_OSX_DEPLOYMENT_TARGET "14.2" CACHE STRING "Minimum macOS deployment version")
project(SukutMac VERSION 0.6.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(SUKUT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/.." CACHE PATH "Sukut workspace")
option(SUKUT_MAC_TESTS_ONLY "Build only the portable tests, without the macOS SDK" OFF)

enable_testing()
add_executable(sukut_mac_audio_test tests/AudioBuffersTest.cpp)
target_include_directories(sukut_mac_audio_test PRIVATE src "${SUKUT_ROOT}/Linux/src" "${SUKUT_ROOT}/Windows/src")
add_test(NAME sukut_mac_audio_buffers COMMAND sukut_mac_audio_test)
if(SUKUT_MAC_TESTS_ONLY)
    return()
endif()

option(SUKUT_MAC_ENGINE_ONLY "Build only the shared engine tests, without the macOS SDK" OFF)
if(NOT APPLE AND NOT SUKUT_MAC_ENGINE_ONLY)
    message(FATAL_ERROR "Sukut.app requires Apple Clang and the macOS SDK. Set SUKUT_MAC_TESTS_ONLY=ON for portable tests.")
endif()


set(SUKUT_DEPS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/build/deps" CACHE PATH "Pinned shared engine dependencies")
set(SUKUT_AUDIO OFF CACHE BOOL "Skip PipeWire in the macOS build")
set(SUKUT_WINDOW OFF CACHE BOOL "Skip GTK in the macOS build")
set(SUKUT_DEV_TOOLS OFF CACHE BOOL "Skip shared engine developer tools")
add_subdirectory("${SUKUT_ROOT}/Linux" "${CMAKE_CURRENT_BINARY_DIR}/shared-engine" EXCLUDE_FROM_ALL)

if(APPLE)
    # The shared non-Windows implementation uses Linux SYS_gettid and nice.
    # Supply the Mac worker instead without changing the Linux or Windows build.
    set_source_files_properties("${SUKUT_ENGINE_SOURCE}/realtime/ProcessingThreadTask.cpp"
        TARGET_DIRECTORY cleanwave_realtime PROPERTIES HEADER_FILE_ONLY TRUE)
    target_sources(cleanwave_realtime PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src/ProcessingThreadTask.cpp")
endif()
add_executable(sukut_mac_engine_test tests/EngineSmoke.cpp)
target_link_libraries(sukut_mac_engine_test PRIVATE cleanwave_realtime)
add_test(NAME sukut_mac_engine_model COMMAND sukut_mac_engine_test "${SUKUT_ROOT}/Windows/assets/engine")
if(SUKUT_MAC_ENGINE_ONLY)
    return()
endif()
enable_language(OBJCXX)
add_executable(sukut_mac_bridge_test tests/AudioBridgeTest.mm src/bridge/SukutAudio.mm)
target_include_directories(sukut_mac_bridge_test PRIVATE src "${SUKUT_ROOT}/Linux/src" "${SUKUT_ROOT}/Windows/src")
set_target_properties(sukut_mac_bridge_test PROPERTIES OBJCXX_STANDARD 20 OBJCXX_STANDARD_REQUIRED YES OBJCXX_EXTENSIONS OFF)
target_compile_options(sukut_mac_bridge_test PRIVATE -fobjc-arc -fobjc-arc-exceptions -Wall -Wextra)
target_link_libraries(sukut_mac_bridge_test PRIVATE "-framework Foundation")
add_test(NAME sukut_mac_audio_bridge COMMAND sukut_mac_bridge_test)

# The filtered video player is shared with the iPhone app.
set(SUKUT_VIDEO "${SUKUT_ROOT}/iPhone/Engine")
set(SUKUT_VIDEO_SOURCES "${SUKUT_VIDEO}/VideoFilter.mm" "${SUKUT_VIDEO}/SukutFilter.cpp")
set(SUKUT_VIDEO_LIBRARIES "-framework Foundation" "-framework AVFoundation" "-framework CoreGraphics" "-framework CoreMedia" "-framework MediaToolbox")
option(SUKUT_MAC_CAPTURE_TEST "Build the end-to-end sound test (needs a loopback device to run)" OFF)
if(SUKUT_MAC_CAPTURE_TEST)
    add_executable(sukut_mac_capture_test tests/CaptureTest.mm src/AudioSession.mm)
    target_include_directories(sukut_mac_capture_test PRIVATE src "${SUKUT_ROOT}/Linux/src")
    target_compile_options(sukut_mac_capture_test PRIVATE -Wall -Wextra -fobjc-arc -fobjc-arc-exceptions)
    set_target_properties(sukut_mac_capture_test PROPERTIES OBJCXX_STANDARD 20 OBJCXX_STANDARD_REQUIRED YES OBJCXX_EXTENSIONS OFF)
    target_link_libraries(sukut_mac_capture_test PRIVATE cleanwave_realtime
        "-framework AppKit" "-framework AVFoundation" "-framework AudioToolbox" "-framework CoreAudio")
    add_executable(sukut_mac_video_test tests/VideoTest.mm "${SUKUT_VIDEO}/VideoCheck.mm" ${SUKUT_VIDEO_SOURCES})
    target_include_directories(sukut_mac_video_test PRIVATE "${SUKUT_VIDEO}")
    target_compile_definitions(sukut_mac_video_test PRIVATE SUKUT_CHECKS=1)
    target_compile_options(sukut_mac_video_test PRIVATE -Wall -Wextra -ffp-contract=off "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc;-fobjc-arc-exceptions>")
    set_target_properties(sukut_mac_video_test PROPERTIES OBJCXX_STANDARD 20 OBJCXX_STANDARD_REQUIRED YES OBJCXX_EXTENSIONS OFF)
    target_link_libraries(sukut_mac_video_test PRIVATE cleanwave_realtime ${SUKUT_VIDEO_LIBRARIES})
endif()
# Unix Makefiles has no Swift compiler support. build.sh configures one architecture
# per directory. swiftc produces one object for that entire slice, including @main.
file(GLOB_RECURSE app_swift CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/app/*.swift")
file(GLOB bridge_headers CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/bridge/*.h")
set(swift_object "${CMAKE_CURRENT_BINARY_DIR}/SukutUI.o")
set(swift_target "${CMAKE_OSX_ARCHITECTURES}-apple-macosx${CMAKE_OSX_DEPLOYMENT_TARGET}")
execute_process(COMMAND xcrun --find swiftc OUTPUT_VARIABLE swiftc OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
get_filename_component(swift_bin "${swiftc}" DIRECTORY)
add_custom_command(OUTPUT "${swift_object}"
    COMMAND xcrun swiftc -swift-version 5 -parse-as-library -module-name Sukut -whole-module-optimization -O
        -target "${swift_target}" -I "${SUKUT_VIDEO}"
        -import-objc-header "${CMAKE_CURRENT_SOURCE_DIR}/src/bridge/Bridging.h"
        -c ${app_swift} -o "${swift_object}"
    DEPENDS ${app_swift} ${bridge_headers} "${SUKUT_VIDEO}/VideoFilter.h" "${CMAKE_CURRENT_SOURCE_DIR}/CMakeLists.txt"
    VERBATIM)
set_source_files_properties("${swift_object}" PROPERTIES EXTERNAL_OBJECT TRUE GENERATED TRUE)
add_executable(Sukut MACOSX_BUNDLE
    "${swift_object}" src/bridge/SukutAudio.mm src/bridge/SukutPhone.mm src/AudioSession.mm ${SUKUT_VIDEO_SOURCES} "${SUKUT_ROOT}/Linux/src/window/PhoneTools.cpp")
target_include_directories(Sukut PRIVATE src "${SUKUT_VIDEO}" "${SUKUT_ROOT}/Linux/src")
target_compile_options(Sukut PRIVATE -Wall -Wextra -ffp-contract=off "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc;-fobjc-arc-exceptions>")
set_target_properties(Sukut PROPERTIES
    SKIP_BUILD_RPATH TRUE
    OBJCXX_STANDARD 20
    OBJCXX_STANDARD_REQUIRED YES
    OBJCXX_EXTENSIONS OFF
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/out"
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/resources/Info.plist.in")
target_link_directories(Sukut PRIVATE "${swift_bin}/../lib/swift/macosx" /usr/lib/swift)
target_link_options(Sukut PRIVATE "-Wl,-rpath,/usr/lib/swift")
target_link_libraries(Sukut PRIVATE cleanwave_realtime "-framework SwiftUI" "-framework QuartzCore"
    "-framework AppKit" "-framework AVFoundation" "-framework AudioToolbox" "-framework CoreAudio"
    "-framework ServiceManagement" "-framework AVKit" "-framework UniformTypeIdentifiers" ${SUKUT_VIDEO_LIBRARIES})

function(bundle_file source folder)
    if(NOT EXISTS "${source}")
        message(FATAL_ERROR "Missing bundle input ${source}")
    endif()
    set_source_files_properties("${source}" PROPERTIES MACOSX_PACKAGE_LOCATION "Resources/${folder}")
    target_sources(Sukut PRIVATE "${source}")
endfunction()

find_program(SIPS sips REQUIRED)
find_program(ICONUTIL iconutil REQUIRED)
set(iconset "${CMAKE_CURRENT_BINARY_DIR}/Sukut.iconset")
file(MAKE_DIRECTORY "${iconset}")
set(art "${SUKUT_ROOT}/Linux/data/icons/hicolor/512x512/apps/io.github.altarafiya.Sukut.png")
set(icons)
foreach(size IN ITEMS 16 32 128 256 512)
    foreach(scale IN ITEMS 1 2)
        math(EXPR pixels "${size} * ${scale}")
        set(filename "icon_${size}x${size}")
        if(scale EQUAL 2)
            string(APPEND filename "@2x")
        endif()
        set(icon "${iconset}/${filename}.png")
        add_custom_command(OUTPUT "${icon}" COMMAND "${SIPS}" -z "${pixels}" "${pixels}" "${art}" --out "${icon}"
            DEPENDS "${art}" VERBATIM)
        list(APPEND icons "${icon}")
    endforeach()
endforeach()
set(icns "${CMAKE_CURRENT_BINARY_DIR}/Sukut.icns")
add_custom_command(OUTPUT "${icns}" COMMAND "${ICONUTIL}" -c icns -o "${icns}" "${iconset}" DEPENDS ${icons} VERBATIM)
set_source_files_properties("${icns}" PROPERTIES MACOSX_PACKAGE_LOCATION "Resources" GENERATED TRUE)
target_sources(Sukut PRIVATE "${icns}")
file(GLOB arabic_tables CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/resources/ar.lproj/*.strings")
foreach(table IN LISTS arabic_tables)
    bundle_file("${table}" "ar.lproj")
endforeach()

foreach(mark IN ITEMS soft wave wordmark gold blue pulse)
    bundle_file("${SUKUT_ROOT}/Linux/data/icons/marks/${mark}.png" marks)
endforeach()

foreach(file IN ITEMS separator.tflite window_576_q15.bin window_960_q15.bin)
    bundle_file("${SUKUT_ROOT}/Windows/assets/engine/${file}" engine)
endforeach()

set(companion "${CMAKE_CURRENT_SOURCE_DIR}/companion")
file(READ "${companion}/Sukut.apk.version" companion_version)
string(REGEX REPLACE "[ \t\r\n]+" " " companion_version "${companion_version}")
string(STRIP "${companion_version}" companion_version)
if(NOT companion_version STREQUAL "${PROJECT_VERSION} 104")
    message(FATAL_ERROR "Sukut ${PROJECT_VERSION} for Mac needs the Android app ${PROJECT_VERSION} with version code 104 in Mac/companion")
endif()
foreach(file IN ITEMS Sukut.apk activate-worker.sh)
    file(READ "${companion}/${file}.sha256" expected)
    string(STRIP "${expected}" expected)
    string(TOLOWER "${expected}" expected)
    file(SHA256 "${companion}/${file}" actual)
    if(NOT actual STREQUAL expected)
        message(FATAL_ERROR "Invalid companion file: ${file}")
    endif()
    bundle_file("${companion}/${file}" android)
    bundle_file("${companion}/${file}.sha256" android)
endforeach()
bundle_file("${companion}/Sukut.apk.version" android)

foreach(entry
        "TensorFlow-Lite|${SUKUT_DEPS_DIR}/src/tensorflow-2.16.1/LICENSE"
        "KissFFT|${SUKUT_DEPS_DIR}/src/kissfft-131.1.0/COPYING"
        "FXdiv|${SUKUT_DEPS_DIR}/src/FXdiv-63058eff77e11aa15bf531df5dd34395ec3017c8/LICENSE"
        "Abseil|${SUKUT_DEPS_DIR}/prefetch/abseil-cpp/LICENSE"
        "Eigen|${SUKUT_DEPS_DIR}/prefetch/eigen/COPYING.MPL2"
        "Eigen|${SUKUT_DEPS_DIR}/prefetch/eigen/COPYING.BSD"
        "Eigen|${SUKUT_DEPS_DIR}/prefetch/eigen/COPYING.README"
        "FlatBuffers|${SUKUT_DEPS_DIR}/prefetch/flatbuffers/LICENSE"
        "Gemmlowp|${SUKUT_DEPS_DIR}/prefetch/gemmlowp/LICENSE"
        "RUY|${SUKUT_DEPS_DIR}/prefetch/ruy/LICENSE"
        "FarmHash|${SUKUT_DEPS_DIR}/prefetch/farmhash/COPYING"
        "FFT2D|${SUKUT_DEPS_DIR}/prefetch/fft2d/readme.txt"
        "cpuinfo|${SUKUT_DEPS_DIR}/prefetch/cpuinfo/LICENSE"
        "ml_dtypes|${SUKUT_DEPS_DIR}/prefetch/ml_dtypes/LICENSE"
        "Pthreadpool|${SUKUT_DEPS_DIR}/prefetch/pthreadpool-source/LICENSE")
    string(REPLACE "|" ";" license "${entry}")
    list(GET license 0 name)
    list(GET license 1 path)
    bundle_file("${path}" "licenses/${name}")
endforeach()
