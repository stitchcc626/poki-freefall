#!/usr/bin/env bash
set -euo pipefail
export HOME=/home/simbox
export PATH="/home/simbox/.local/share/x86sim-dev/swift/usr/bin:/home/simbox/.local/share/x86sim-dev/bin:/home/simbox/.local/bin:/home/simbox/.cargo/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
SRC=/mnt/d/workspaces/deepseekworkspace/20261216_v1/upstream/poki
DST=/home/simbox/projects/poki-freefall
case "$1" in
  sync)
    mkdir -p "$DST"
    rsync -a --delete --exclude .git --exclude build --exclude .deps --exclude node_modules "$SRC/" "$DST/"
    echo SYNC_OK
    ;;
  xcodegen)
    cd "$DST"
    ~/projects/XcodeGen/.build/release/xcodegen generate --spec native/ios-app/project.yml 2>&1 | tail -15
    ls native/ios-app/*.xcodeproj 2>/dev/null
    ;;
  pillow)
    python3 -m pip --version || true
    python3 -m pip install --user --break-system-packages pillow 2>&1 | tail -3 || true
    python3 -c 'import PIL; print("PIL", PIL.__version__)' 2>&1 | tail -1
    ;;
  assets)
    cd "$DST"
    python3 /mnt/d/workspaces/deepseekworkspace/20261216_v1/scripts/make-assets-linux.py "$DST/native/ios-app" 2>&1 | tail -8
    ;;
  stubcodex)
    cd "$DST"
    LIB=build/codex-voice/aarch64-apple-ios/target/aarch64-apple-ios/release
    mkdir -p "$LIB" /tmp/ffstub
    printf '%s\n' '#include <stdbool.h>' 'typedef void (*PokiCodexEvent)(const char *);' '/* Freefall local build: Codex Voice is not built; the two entry points report unavailable. */' 'bool poki_codex_start(const char *home, PokiCodexEvent event) { (void)home; (void)event; return false; }' 'bool poki_codex_send(const char *message) { (void)message; return false; }' > /tmp/ffstub/stub.c
    ~/ios-shim/bin/clang -c /tmp/ffstub/stub.c -o /tmp/ffstub/stub.o
    /usr/lib/llvm-18/bin/llvm-ar --format=darwin rcs "$LIB/libpoki_codex_voice.a" /tmp/ffstub/stub.o
    file "$LIB/libpoki_codex_voice.a" | head -1
    python3 -c 'import pathlib; p=pathlib.Path("native/codex-voice/build.sh"); t=p.read_text(); t=t.replace("set -euo pipefail", "set -euo pipefail\nif [[ \"${1:-}\" == build ]]; then echo Codex Voice stub: local build skips codex-rs; exit 0; fi", 1); p.write_text(t)'
    head -5 native/codex-voice/build.sh | tail -2
    ;;
  launcher)
    cd "$DST"
    export PATH="$HOME/.cargo/bin:$HOME/ios-shim/bin:$HOME/.local/share/x86sim-dev/bin:$HOME/.local/bin:/usr/bin:/bin:$PATH"
    bash native/launcher/fetch-idevice.sh 2>&1 | tail -2
    export CC_aarch64_apple_ios="$HOME/ios-shim/bin/clang"
    export CARGO_TARGET_AARCH64_APPLE_IOS_LINKER="$HOME/ios-shim/bin/clang"
    cargo build --release --locked --target aarch64-apple-ios --manifest-path native/launcher/Cargo.toml > /tmp/launcher-build.log 2>&1; echo LAUNCHER_EXIT=$?
    tail -8 /tmp/launcher-build.log
    ls -la native/launcher/target/aarch64-apple-ios/release/libpoki_launcher.a 2>/dev/null || true
    ;;
  xcodegen2)
    cd "$DST"
    ~/projects/XcodeGen/.build/release/xcodegen generate --spec native/ios-app/project-external.yml 2>&1 | tail -4
    ;;
  build)
    cd "$DST"
    export PATH="/home/simbox/.swiftpm/swift-sdks/darwin.artifactbundle/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin:/usr/lib/llvm-18/bin:/home/simbox/.local/share/x86sim-dev/swift/usr/bin:/home/simbox/.local/share/x86sim-dev/bin:/home/simbox/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
    export SIMBOX_X86SIM_BIN="$HOME/downloads/x86sim-0.15.0-x86_64.AppImage" APPIMAGE_EXTRACT_AND_RUN=1
    export SWIFT_COMPILATION_MODE=incremental
    xcodebuild build -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build/app-external -jobs 6 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ARCHS=arm64 > /tmp/app-build.log 2>&1
    echo BUILD_EXIT=$?
    tail -40 /tmp/app-build.log
    ;;
  fixcrlf)
    find "$DST" -type f \( -name '*.sh' -o -name '*.py' -o -name '*.patch' \) -not -path '*/node_modules/*' -exec sed -i 's/\r$//' {} +
    find "$DST" -type f -name '*.sh' -exec chmod +x {} +
    echo CRLF_FIXED
    ;;
  diag)
    echo '--- procs ---'; ps -eo pid,etime,pcpu,comm | grep -E 'xcodebuild|swift|x86sim|cargo|rustc|AppImage' | grep -v grep | head -12
    echo '--- sizes ---'; wc -c /tmp/app-build.log /tmp/launcher-build.log 2>/dev/null
    echo '--- app log tail ---'; tail -6 /tmp/app-build.log 2>/dev/null
    echo '--- launcher log tail ---'; tail -6 /tmp/launcher-build.log 2>/dev/null
    echo '--- core log tail ---'; tail -3 /tmp/core-test.log 2>/dev/null
    ;;
  errs)
    grep -n -m 25 -i -E 'error:|not found|metal' /tmp/app-build.log | head -40
    ;;
  errtail)
    tail -70 /tmp/app-build.log | cut -c1-260
    ;;
  fakemetal)
    mkdir -p "$HOME/fake-metal/bin"
    for tool in metal metallib metal-ar; do cp /mnt/d/workspaces/deepseekworkspace/20261216_v1/scripts/fake-metal-tool.sh "$HOME/fake-metal/bin/$tool"; chmod +x "$HOME/fake-metal/bin/$tool"; done
    ls "$HOME/fake-metal/bin"
    ;;
  build2)
    cd "$DST"
    export PATH="$HOME/fake-metal/bin:/home/simbox/.swiftpm/swift-sdks/darwin.artifactbundle/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin:/usr/lib/llvm-18/bin:/home/simbox/.local/share/x86sim-dev/swift/usr/bin:/home/simbox/.local/share/x86sim-dev/bin:/home/simbox/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
    export SIMBOX_X86SIM_BIN="$HOME/downloads/x86sim-0.15.0-x86_64.AppImage" APPIMAGE_EXTRACT_AND_RUN=1
    export SWIFT_COMPILATION_MODE=incremental
    xcodebuild build -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build/app-external -jobs 6 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ARCHS=arm64 > /tmp/app-build.log 2>&1
    echo BUILD_EXIT=$?
    tail -25 /tmp/app-build.log | cut -c1-240
    ;;
  metalcmd)
    grep -m 1 -F 'fake-metal/bin/metal -c' /tmp/app-build.log | tr ' ' '\n' | tail -30
    ;;
  package)
    cd "$DST"
    APP=native/ios-app/build/app-external/Build/Products/Debug-iphoneos/Poki.app
    if [ ! -d "$APP" ]; then echo NO_APP_AT $APP; ls native/ios-app/build/app-external/Build/Products 2>/dev/null; exit 1; fi
    rm -f "$APP/Poki.debug.dylib" "$APP/__preview.dylib"
    rm -rf /tmp/ff-ipa && mkdir -p /tmp/ff-ipa/Payload && cp -R "$APP" /tmp/ff-ipa/Payload/
    OUT=/mnt/d/workspaces/deepseekworkspace/20261216_v1/output/PokiFreefall-unsigned.ipa
    mkdir -p /mnt/d/workspaces/deepseekworkspace/20261216_v1/output
    rm -f "$OUT"
    (cd /tmp/ff-ipa && zip -qry "$OUT" Payload)
    ls -la "$OUT"
    unzip -l "$OUT" | grep -E 'Poki.app/Poki$|Info.plist|PlugIns' | head -6
    ;;
  diag3)
    echo '--- busy ---'; ps -eo etime,pcpu,args --sort=-pcpu | grep -E 'swift-frontend|clang|ld64|swift-driver|xcodebuild|swbuild' | grep -v grep | head -4 | cut -c1-300
    echo '--- log tail ---'; tail -8 /tmp/app-build.log | cut -c1-240
    echo '--- products count ---'; ls "$DST/native/ios-app/build/app-external/Build/Products/Debug-iphoneos" | wc -l
    echo '--- .o count ---'; find "$DST/native/ios-app/build/app-external/Build/Intermediates.noindex" -name '*.o' | wc -l
    ;;
  build3)
    cd "$DST"
    export PATH="$HOME/fake-metal/bin:/home/simbox/.swiftpm/swift-sdks/darwin.artifactbundle/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin:/usr/lib/llvm-18/bin:/home/simbox/.local/share/x86sim-dev/swift/usr/bin:/home/simbox/.local/share/x86sim-dev/bin:/home/simbox/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
    export SIMBOX_X86SIM_BIN="$HOME/downloads/x86sim-0.15.0-x86_64.AppImage" APPIMAGE_EXTRACT_AND_RUN=1
    export SWIFT_COMPILATION_MODE=incremental
    xcodebuild build -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build/app-external -jobs 6 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ARCHS=arm64 ENABLE_DEBUG_DYLIB=NO > /tmp/app-build.log 2>&1
    echo BUILD_EXIT=$?
    tail -12 /tmp/app-build.log | cut -c1-240
    ;;
  *) echo "unknown step $1"; exit 2 ;;
esac