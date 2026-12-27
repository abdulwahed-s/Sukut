# Sukut for Mac

Removes music from the sound of your Mac while it plays, from all apps or from one app you choose. It also plays your own videos and recordings with the music removed and saves filtered copies of them. A native app in English and Arabic, light and dark.

- **Audio.** Turn filtering on and choose the source, the output, the mode and the amplification. The menu bar has the same controls.
- **Open Video.** A video or sound file plays filtered in its own window, and a filtered copy can be saved.
- **Filter a File.** A list of files, each with its own mode, amplification, start and end. The copies are made one after the other. The originals are not changed.
- **Phone.** Installs and activates Sukut on an Android phone over USB, with Google's `adb`.
- **Modes.** Music Filter keeps speech and background. Custom Mix sets the background from −20 to +10 dB. Strict keeps speech only.

## Requirements

- macOS 14.2 or newer, on Apple Silicon or Intel.
- **System Audio Recording** permission for live filtering. macOS asks the first time. Later it is in **System Settings → Privacy & Security → Screen & System Audio Recording**. Playing and saving your own files works without it.
- To build: Xcode 26 or newer.
- For the Phone page: `adb` from Google's platform tools. Sukut looks in the usual Android SDK and Homebrew folders, or you choose it on the page.

## Building

These files are not in this repository. The maintainer supplies them:

| Path | What it is |
| --- | --- |
| `Windows/assets/engine/separator.tflite`, `window_576_q15.bin`, `window_960_q15.bin` | Sukut's separation model and its two window tables |
| `Windows/src/model/AssetSeal.h` | The loader for these files |
| `Windows/deps/dependency-sources` | The sources that TensorFlow Lite 2.16.1 fetches for itself, as the Windows build uses them |
| `Mac/companion/Sukut.apk`, `Sukut.apk.sha256`, `Sukut.apk.version` | The signed Android app that the Phone page installs: version 0.6.1, code 104 |

```sh
bash Mac/scripts/build.sh arm64
open Mac/build/arm64/out/Sukut.app
```

- The script stops first and names the files that are missing.
- The first run downloads CMake, Google's `adb` and the pinned sources, checks their SHA-256 and keeps them in `Mac/build`.
- `x86_64` and `universal` are also accepted. The automatic tests run for the architecture of the Mac that builds.
- `SUKUT_MAC_JOBS` sets the number of parallel jobs.
- `SUKUT_MAC_SIGNING_IDENTITY` signs with your own certificate. Without it the app is signed only for this Mac, and macOS can ask for the permission again after each build.
- `bash Mac/scripts/package.sh arm64` puts the finished app into a disk image in `Mac/dist`.

Keep the whole repository together: the engine comes from `Windows/src` through `Linux/CMakeLists.txt`, the video player from `iPhone/Engine`, and the phone tools and icons from `Linux`.

## How it works

**Live sound**

1. `AudioSession` creates a private Core Audio tap for all apps or for the chosen one. The tap mutes the original while Sukut reads it.
2. The sound goes through the same engine as on Windows and Linux, on a thread of its own.
3. `AVAudioEngine` plays the filtered sound on the chosen output.
4. Turning Sukut off removes the tap, and macOS plays the original again. macOS also removes it when the app ends or crashes.

Once a second the app checks the session. It starts again when the output changes and stops with a readable reason when something fails. It also starts again after sleep and after switching users. If the chosen app has closed, Sukut stays off and asks for a source. It never widens to all sound by itself.

**Videos and files** go through `SukutVideo` in `iPhone/Engine`, which the iPhone app shares. The sound is filtered ahead of the picture, and a part that is not ready is silent. A saved copy keeps the picture as it is and gets a new sound track. For that reason a cut starts at a complete picture. Some edited videos must be encoded again.

Sound and files stay on the Mac. A filtered copy is saved only when the person asks for it.

## Folders

| Folder | Contents |
| --- | --- |
| `src/AudioSession.mm`, `src/AudioBuffers.h` | The tap, the output, sound conversion, queues and amplification |
| `src/ProcessingThreadTask.cpp` | The priority of the engine's thread on a Mac |
| `src/bridge` | The only place where Swift meets C++: `SukutAudio`, `SukutPhone` and the error texts |
| `src/app/Core`, `src/app/Design` | Models, saved choices, navigation and languages. Cards, waves, colors and Sukut's marks |
| `src/app/Audio`, `src/app/MenuBar` | The main page and the menu bar. `Lifecycle.swift` handles sleep, switching users and Quit |
| `src/app/Video`, `src/app/Files` | The player, "Filter a File" and the copies |
| `src/app/Phone`, `companion` | The Android setup and the files it copies to the phone |
| `src/app/Appearance`, `Settings`, `Setup`, `Help`, `News` | The other pages, each with its own Arabic table |
| `resources/ar.lproj` | The Arabic texts, one table for each feature |
| `scripts`, `tests` | Building, the disk image and the tests |

## Working on it

- CMake finds new Swift files and Arabic tables by itself. Swift file names must be unique.
- Texts are written as `L("Phone", "Status")`, with `"Status" = "الحالة";` in `resources/ar.lproj/Phone.strings`. `scripts/check-strings.sh` stops the build when a translation is missing.
- Call `AudioSession` only from the bridge's queue. Starting waits while macOS asks for permission.
- `ui-dev.sh` builds the interface quickly with the objects of a finished arm64 build. The preview has its own bundle identifier and settings:

  ```sh
  bash Mac/scripts/ui-dev.sh Mac/build/ui
  open -n Mac/build/ui/Sukut.app --args -setupSeen YES -page audio -previewState on -previewMode 2 -AppleLanguages "(ar)"
  ```

  `-previewState` shows a state without capturing sound. Release builds ignore it.

## Tests

`build.sh` runs three tests after every build: sound conversion and queues (`AudioBuffersTest.cpp`), the engine with the real model (`EngineSmoke.cpp`) and the bridge (`AudioBridgeTest.mm`).

These use the preview from `ui-dev.sh` and open its windows without sound. The first two need ffmpeg:

```sh
bash Mac/scripts/test-video.sh
bash Mac/scripts/test-files.sh en
Mac/tests/fake-adb --test
```

`fake-adb` stands in for real phones and never calls the real `adb`.

`CaptureTest.mm` measures the live sound path with test tones, and `VideoTest.mm` measures the video player. Both need a stand-in engine that treats sound above 3 kHz as music. It is not in this repository, and the maintainer supplies it. The first one also needs the free [BlackHole](https://github.com/ExistentialAudio/BlackHole) 2ch device as the Mac's output, and the second one needs the clips from `iPhone/Tests/videos/make-clips.sh`.

```sh
SUKUT_MAC_CAPTURE_TEST=ON bash Mac/scripts/build.sh arm64
Mac/build/arm64/sukut_mac_capture_test <engine folder>
Mac/build/arm64/sukut_mac_video_test <engine folder> iPhone/Tests/videos
```

The buffer test also builds without a Mac, with CMake and a C++20 compiler:

```sh
cmake -S Mac -B Mac/build/portable -DSUKUT_MAC_TESTS_ONLY=ON
cmake --build Mac/build/portable
ctest --test-dir Mac/build/portable --output-on-failure
```

## Limits

- Protected sound may not reach Sukut, and some music can remain.
- Filtering adds a short delay to live sound.
- A chosen app must be chosen again after Sukut was closed.
- Videos and files must be in a format that macOS can play, such as MP4 or MOV.
- After a jump in a video there can be a short silence until the filtered sound is ready.
