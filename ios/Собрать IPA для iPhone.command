#!/bin/bash
cd "$(dirname "$0")"
chmod +x ./build-ipa.sh
./build-ipa.sh
STATUS=$?
echo ""
if [ $STATUS -ne 0 ]; then
  echo "Сборка завершилась с кодом $STATUS."
fi
read -n 1 -s -r -p "Нажмите любую клавишу для закрытия..."
echo ""
exit $STATUS
