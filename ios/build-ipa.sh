#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

echo "=== Сборка неподписанного KinoWatch для iPhone (GBox) ==="

if ! command -v xcodebuild >/dev/null 2>&1 || ! xcodebuild -version >/dev/null 2>&1; then
  echo ""
  echo "Ошибка: на Mac не установлен полный Xcode (нужен именно Xcode из App Store, не только Command Line Tools)."
  echo "Что делать:"
  echo "  1) Установите Xcode из App Store и один раз откройте его, чтобы принять лицензию;"
  echo "     затем снова запустите этот скрипт."
  echo "  2) ИЛИ без установки Xcode: залейте эту папку в приватный репозиторий GitHub —"
  echo "     внутри уже готов workflow .github/workflows/build-ipa.yml, он соберёт IPA в облаке за ~2 минуты."
  exit 1
fi

echo "1/3 Очистка временной папки build/ и dist/..."
rm -rf build dist
mkdir -p build dist

echo "2/3 Компиляция Release arm64 без подписи (xcodegen и Homebrew не нужны)..."
xcodebuild \
  -project KinoWatch.xcodeproj \
  -scheme KinoWatch \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  ONLY_ACTIVE_ARCH=NO \
  ARCHS=arm64 \
  build

APP_PATH="build/DerivedData/Build/Products/Release-iphoneos/KinoWatch.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Ошибка: не найден $APP_PATH"
  exit 1
fi

echo "3/3 Упаковка Payload/KinoWatch.app в .ipa..."
mkdir -p build/Payload
cp -R "$APP_PATH" build/Payload/
(cd build && zip -r -y "../dist/KinoWatch-iOS-1.3.6.ipa" Payload >/dev/null)

echo ""
echo "Готово! Неподписанный IPA сохранён в:"
echo "  $(pwd)/dist/KinoWatch-iOS-1.3.6.ipa"
echo "Перекиньте его на iPhone и установите через GBox."
open "$(pwd)/dist" 2>/dev/null || true
