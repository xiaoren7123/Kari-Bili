#!/bin/bash
# Appcircle「Custom Script」步骤里执行：bash ci/appcircle-build.sh
set -euxo pipefail
cd "$AC_REPOSITORY_DIR"
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
xcodebuild -version

xcodebuild -resolvePackageDependencies -project DarockBili.xcodeproj -scheme MeowBili

xcodebuild archive \
  -project DarockBili.xcodeproj \
  -scheme MeowBili \
  -configuration "Darock Alternative" \
  -destination "generic/platform=iOS" \
  -archivePath "$AC_TEMP_DIR/KariBili.xcarchive" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""

mkdir -p "$AC_TEMP_DIR/Payload"
cp -R "$AC_TEMP_DIR/KariBili.xcarchive/Products/Applications/KariBili.app" "$AC_TEMP_DIR/Payload/"
cd "$AC_TEMP_DIR"
zip -qry raw.ipa Payload
ls -lh raw.ipa
unzip -l raw.ipa | grep -c "Watch" || true
python3 "$AC_REPOSITORY_DIR/ci/fix-ipa-utf8.py" raw.ipa "$AC_OUTPUT_DIR/KariBili-unsigned.zip"
rm -rf Payload raw.ipa KariBili.xcarchive
ls -lh "$AC_OUTPUT_DIR"
