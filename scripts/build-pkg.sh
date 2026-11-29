#!/bin/bash
# Builds the Release app with build-release.sh and wraps it in an installer package that
# installs BiliNext.app into /Applications. Like the ZIP, it relies on Homebrew's mpv.
set -euo pipefail
cd "$(dirname "$0")/.."
test "$(uname -m)" = arm64
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    # SwiftUI macros come from Xcode; the Command Line Tools alone cannot build the app.
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if command -v brew >/dev/null; then
    # mpv's pkg-config file requires keg-only libarchive.
    libarchive_pc="$(brew --prefix libarchive 2>/dev/null)/lib/pkgconfig"
    if [ -d "$libarchive_pc" ]; then
        export PKG_CONFIG_PATH="$libarchive_pc${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    fi
fi
version="${BILINEXT_VERSION:-0.1.0}"
build_number="${BILINEXT_BUILD_NUMBER:-1}"
export BILINEXT_VERSION="$version" BILINEXT_BUILD_NUMBER="$build_number"
bash scripts/build-release.sh

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/root" "$work/scripts"
ditto build/BiliNext.app "$work/root/BiliNext.app"
# Without this, Installer "upgrades" any other BiliNext.app it finds (such as build/)
# instead of installing into /Applications.
pkgbuild --analyze --root "$work/root" "$work/component.plist" >/dev/null
/usr/libexec/PlistBuddy -c "Add :0:BundleIsRelocatable bool false" "$work/component.plist"
cat > "$work/scripts/preinstall" <<'SH'
#!/bin/sh
# BiliNext links Homebrew's mpv; refuse to install an app that cannot launch.
if [ ! -e /opt/homebrew/opt/mpv/lib/libmpv.2.dylib ]; then
    echo "BiliNext requires Homebrew mpv: brew install mpv" >&2
    exit 1
fi
exit 0
SH
chmod 755 "$work/scripts/preinstall"
pkgbuild --root "$work/root" --component-plist "$work/component.plist" \
    --scripts "$work/scripts" --identifier me.nickxu.BiliNext.pkg \
    --version "$version" --install-location /Applications "$work/BiliNext.pkg" >/dev/null
cat > "$work/distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>BiliNext $version</title>
    <options customize="never" require-scripts="false" hostArchitectures="arm64"/>
    <domains enable_localSystem="true"/>
    <volume-check>
        <allowed-os-versions><os-version min="26.0"/></allowed-os-versions>
    </volume-check>
    <choices-outline><line choice="default"/></choices-outline>
    <choice id="default" title="BiliNext">
        <pkg-ref id="me.nickxu.BiliNext.pkg"/>
    </choice>
    <pkg-ref id="me.nickxu.BiliNext.pkg" version="$version">BiliNext.pkg</pkg-ref>
</installer-gui-script>
XML
mkdir -p dist
package="dist/BiliNext-${version}-arm64.pkg"
rm -f "$package"
productbuild --distribution "$work/distribution.xml" --package-path "$work" "$package"
shasum -a 256 "$package"
