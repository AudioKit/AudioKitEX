# Building AudioKitEX as XCFrameworks

This directory contains optional tooling for building AudioKitEX as precompiled
XCFrameworks for iOS and macOS. The existing Swift Package Manager workflow
remains unchanged, and `Package.swift` is not involved in this build path.

## Requirements

- Xcode 27
- A clean checkout based on an AudioKitEX release tag
- iOS 15 deployment support
- macOS 12 deployment support
- A compatible AudioKit build directory containing `AudioKit.xcframework` and
  `BUILD_INFO.md`

The default compatible AudioKit release is `5.7.2`. Set
`AUDIOKIT_REQUIRED_RELEASE` to explicitly build against another compatible
release.

## Build

To build with a double-click, open `build.command` in
Finder. The wrapper uses sibling `AudioKitBinary` and `AudioKitEXBinary`
directories when they exist. If the AudioKit input is missing, it asks for its
path. Set `AUDIOKIT_XCFRAMEWORK_INPUT` or `AUDIOKITEX_XCFRAMEWORK_OUTPUT` to
override either directory.

From the repository root, run:

```sh
./XCFramework/build-xcframework.sh <audiokit-binary-directory> <output-directory>
```

During an interactive terminal run, the script asks for both deployment
targets and whether to include Intel Mac support. Pressing Return selects
iOS 15, macOS 12, and arm64-only macOS slices. Non-interactive builds use the
same defaults without prompting. Use the same choices as the AudioKit input.

Archive steps use a single updating terminal line that reports the current
build step and elapsed time. `xcodebuild` does not expose reliable per-file
progress or an exact percentage for archive operations.

The choices can also be supplied as environment variables for automation:

```sh
XCFRAMEWORK_IOS_DEPLOYMENT_TARGET=18.0 \
XCFRAMEWORK_MACOS_DEPLOYMENT_TARGET=15.0 \
XCFRAMEWORK_MACOS_ARCHITECTURES="arm64 x86_64" \
./XCFramework/build-xcframework.sh <audiokit-binary-directory> <output-directory>
```

`XCFRAMEWORK_MACOS_ARCHITECTURES` accepts `arm64` or `arm64 x86_64`. The
script rejects an AudioKit input built with different
deployment targets or architectures.

The script produces:

- `AudioKitEX.xcframework`
- `CAudioKitEX.xcframework`
- `BUILD_INFO.md` with source, dependency, and toolchain provenance

Each XCFramework contains an arm64 iOS device slice, an arm64/x86_64 iOS
Simulator slice, and a native macOS slice with the selected architectures.
The build includes stable module interfaces and matching dSYMs.

Before installing the output, the script validates architectures, dynamic
linkage, exported symbols, module interfaces, dSYM UUIDs, and source-free iOS
and macOS consumer links. Output replacement is atomic, so a failed build does
not overwrite previously valid artifacts.

This repository does not publish prebuilt artifacts. The generated output can
be packaged by downstream distribution infrastructure when needed.
