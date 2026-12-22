#!/bin/sh
# 앱 파일을 검사 꾸러미에 복사 (CI 와 맥에서 같은 방법): sh ios/Spec/prepare.sh && swift test --package-path ios/Spec
set -e
D=$(cd "$(dirname "$0")" && pwd)
rm -rf "$D/Sources/ASCore/_app"
mkdir -p "$D/Sources/ASCore/_app"
grep -v '^#' "$D/app_files.txt" | grep -v '^$' | while read -r f; do cp "$D/../AnotherSpace/$f" "$D/Sources/ASCore/_app/$f"; done
cp "$D"/Stubs/*.swift "$D/Sources/ASCore/_app/"
ls "$D/Sources/ASCore/_app"
