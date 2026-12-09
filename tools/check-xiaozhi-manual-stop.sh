#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
work="${1:?expected a scratch directory}"
pin=a7d4df5754d16c36545d51beb98d56d8a42758ba
tree=main/xiaozhi-server/core
listen="$tree/handle/textHandler/listenMessageHandler.py"
connection="$tree/connection.py"
mkdir -p "$work/$(dirname "$listen")"
for file in "$listen" "$connection"; do
    curl --fail --silent --show-error --retry 2 \
        "https://raw.githubusercontent.com/xinnan-tech/xiaozhi-esp32-server/$pin/$file" -o "$work/$file"
done
cp "$work/$listen" "$work/before.py"
git -C "$work" apply --check "$root/xiaozhi-manual-stop.patch"
git -C "$work" apply "$root/xiaozhi-manual-stop.patch"
python3 "$root/test-xiaozhi-manual-stop.py" "$work/before.py" "$work/$listen" "$work/$connection"
