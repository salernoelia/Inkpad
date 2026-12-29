#!/bin/zsh
# Runs every test, and builds for iPad, side by side. Fails if any of them does.
# Logs and build products are kept in .build/checks, so that the next run is quick.
cd "${0:A:h}/.." || exit 1
# Git sets these for hooks, where they would confuse the package manager.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

out="$PWD/.build/checks"
mkdir -p "$out"
rm -f "$out"/*.failed(N)

check() {
    local name=$1
    shift
    if "$@" > "$out/$name.log" 2>&1; then
        echo "✓ $name"
    else
        echo "✗ $name, see .build/checks/$name.log"
        touch "$out/$name.failed"
    fi
}

build() {
    local name=$1 destination=$2 action=$3
    # Signed for this Mac alone, so that it works without access to the team.
    check $name xcodebuild -project LibrePath.xcodeproj -scheme LibrePath -destination $destination \
        -derivedDataPath "$out/$name" ENABLE_HARDENED_RUNTIME=NO \
        CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= $action
}

check core swift test --package-path Packages/LibrePathCore &
check platform swift test --package-path Packages/LibrePathPlatform &
build mac 'platform=macOS' test &
build ipad 'generic/platform=iOS Simulator' build &
wait

failed=("$out"/*.failed(N))
if (( $#failed )); then
    grep -hE "error:|✘|recorded an issue" "${failed[@]/%.failed/.log}" | sort -u | head -30
    exit 1
fi
