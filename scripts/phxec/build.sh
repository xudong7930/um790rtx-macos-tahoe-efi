#!/bin/bash
set -e
cd /tmp/pheec
SDK=$(xcrun --show-sdk-path); KH="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
clang++ -c -mkernel -fapple-kext -fno-builtin -fno-common -mno-red-zone -fno-stack-protector \
  -fno-rtti -fno-exceptions -fno-threadsafe-statics \
  -nostdinc -nostdinc++ -I "$KH" -I "$SDK/usr/include" \
  -DKERNEL -DKERNEL_PRIVATE -arch x86_64 -mmacosx-version-min=10.9 \
  -Wall -o PhxEC.o PhxEC.cpp
ld -arch x86_64 -kext -o PhxEC.bin PhxEC.o -platform_version macos 10.9 15.0
rm -rf /tmp/pheec/stage && mkdir -p /tmp/pheec/stage/PhxEC.kext/Contents/MacOS
cp Info.plist /tmp/pheec/stage/PhxEC.kext/Contents/Info.plist
cp PhxEC.bin /tmp/pheec/stage/PhxEC.kext/Contents/MacOS/PhxEC
chmod +x /tmp/pheec/stage/PhxEC.kext/Contents/MacOS/PhxEC
nm /tmp/pheec/stage/PhxEC.kext/Contents/MacOS/PhxEC | grep -i kmod
echo "BUILD OK"
