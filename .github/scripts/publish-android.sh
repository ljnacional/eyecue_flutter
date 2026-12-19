#!/usr/bin/env bash
# Invoked from the isolated publish job, after the signed build has passed.
set -euo pipefail
: "${BUILD_NAME:?}" "${BUILD_NUMBER:?}" "${GITHUB_SHA:?}" "${GITHUB_REPOSITORY:?}" "${ANDROID_HOME:?}"
[[ "$BUILD_NAME" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD_NUMBER" =~ ^[1-9][0-9]{0,8}$ ]]
version="$BUILD_NAME+$BUILD_NUMBER"
tag="v$version"
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]]
[[ "$(git show HEAD:pubspec.yaml | awk '/^version:/{print $2}')" == "$version" ]] ||
  { echo "Set pubspec.yaml to $version before releasing."; exit 1; }
git check-ref-format "refs/tags/$tag"
if git show-ref --verify --quiet "refs/tags/$tag"; then
  [[ "$(git rev-parse "$tag^{commit}")" == "$GITHUB_SHA" ]]
fi
grep -Fx "commit=$GITHUB_SHA" dist/BUILD.txt
grep -Fx "version=$version" dist/BUILD.txt
grep -Fx 'variant=public' dist/BUILD.txt
grep -Fx 'signed_release=true' dist/BUILD.txt
(cd dist && sha256sum -c SHA256SUMS)
mkdir release
cp dist/eyecue-public-release.apk release/EyeCue.apk
cp dist/BUILD.txt THIRD_PARTY_NOTICES.md LICENSE release/
tools=$(find "$ANDROID_HOME/build-tools" -name apksigner -type f | sort -V | tail -1)
tools=$(dirname "$tools")
apk=release/EyeCue.apk
"$tools/apksigner" verify --print-certs "$apk" >release/SIGNER.txt
if grep -qi 'Android Debug' release/SIGNER.txt; then echo 'Debug signer refused'; exit 1; fi
"$tools/aapt" dump badging "$apk" >badging.txt
grep -F "package: name='app.eyecue.mobile' versionCode='$BUILD_NUMBER' versionName='$BUILD_NAME'" badging.txt
"$tools/aapt" dump permissions "$apk" >permissions.txt
if grep -Fq 'android.permission.INTERNET' permissions.txt || grep -q 'application-debuggable' badging.txt; then
  echo 'Unexpected public APK permissions or debug flag'; exit 1
fi
for model in eyecue_v8_campus_only_w8a32 yolo26n-depth_w8a32; do
  unzip -p "$apk" "assets/flutter_assets/assets/$model.tflite" | cmp - "assets/$model.tflite"
done
git archive --format=tar.gz --prefix="eyecue-$tag/" -o "release/eyecue-$tag-source.tar.gz" "$GITHUB_SHA"
(cd release && sha256sum EyeCue.apk *.tar.gz BUILD.txt SIGNER.txt LICENSE THIRD_PARTY_NOTICES.md >SHA256SUMS)
if [[ "${1:-}" == --verify-only ]]; then exit 0; fi
[[ "$GITHUB_REF" == refs/heads/main && "$GITHUB_EVENT_NAME" == workflow_dispatch ]]
repo="https://github.com/$GITHUB_REPOSITORY"
cat >notes.md <<EOF
[**Download EyeCue for Android**]($repo/releases/download/$tag/EyeCue.apk)

Open EyeCue.apk on your Android phone, tap Install and allow camera access when prompted. [Installation help]($repo/blob/$GITHUB_SHA/README.md#install-a-published-release).

This public build works offline. Object and distance estimates can be inaccurate. The matching source archive, license, third-party notices, signer details and checksums are attached below.
EOF
gh release create "$tag" release/* --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
  --title "EyeCue $version for Android" --notes-file notes.md --draft
gh release edit "$tag" --repo "$GITHUB_REPOSITORY" --draft=false --latest
