#!/bin/zsh

set -u

readonly COMMAND_DIRECTORY="${0:A:h}"
readonly SOURCE_ROOT="${COMMAND_DIRECTORY:h}"
readonly BUILD_SCRIPT="${COMMAND_DIRECTORY}/build-xcframework.sh"

audiokit_binary_directory="${AUDIOKIT_XCFRAMEWORK_INPUT:-${SOURCE_ROOT}/../AudioKitBinary}"
if [[ ! -d "${audiokit_binary_directory}" ]]; then
    printf 'AudioKit binary directory [%s]: ' "${audiokit_binary_directory}"
    if IFS= read -r entered_audiokit_directory && [[ -n "${entered_audiokit_directory}" ]]; then
        audiokit_binary_directory="${entered_audiokit_directory}"
    fi
fi

if [[ -n "${AUDIOKITEX_XCFRAMEWORK_OUTPUT:-}" ]]; then
    output_directory="${AUDIOKITEX_XCFRAMEWORK_OUTPUT}"
elif [[ -d "${SOURCE_ROOT}/../AudioKitEXBinary" ]]; then
    output_directory="${SOURCE_ROOT}/../AudioKitEXBinary"
else
    output_directory="${SOURCE_ROOT}/.build/xcframework-output"
fi

readonly AUDIOKIT_BINARY_DIRECTORY="${audiokit_binary_directory}"
readonly OUTPUT_DIRECTORY="${output_directory}"

clear
printf 'AudioKitEX XCFramework builder\n\n'
printf 'AudioKit input directory:\n%s\n\n' "${AUDIOKIT_BINARY_DIRECTORY}"
printf 'Output directory:\n%s\n\n' "${OUTPUT_DIRECTORY}"

if [[ ! -x "${BUILD_SCRIPT}" ]]; then
    printf 'Error: build script was not found or is not executable:\n%s\n' "${BUILD_SCRIPT}" >&2
    build_status=1
else
    "${BUILD_SCRIPT}" "${AUDIOKIT_BINARY_DIRECTORY}" "${OUTPUT_DIRECTORY}"
    build_status="$?"
fi

if [[ "${build_status}" -eq 0 ]]; then
    printf '\nDone. AudioKitEX XCFrameworks were built successfully.\n'
else
    printf '\nThe build failed with exit code %s.\n' "${build_status}" >&2
fi

printf '\nPress Return to close this window...'
read -r

exit "${build_status}"
