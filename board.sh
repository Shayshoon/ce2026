#!/bin/bash
# Clean, build, flash a project to the STM32 board and show its serial output.
#
# usage: ./board.sh [project-dir]     e.g. ./board.sh shake256
#        (with no argument, uses the current directory)
#
# picocom: ctrl+A then ctrl+X to exit.

set -e

PORT=/dev/ttyUSB0
DIR=${1:-.}

cd "$DIR"
[ -f Makefile ] || { echo "no Makefile in $(pwd)"; exit 1; }

sudo -v   # ask for the password now, so picocom starts without waiting later

make clean PLATFORM=stm32 > /dev/null
make PLATFORM=stm32
make flash-stm32 PLATFORM=stm32

# Flashing already ran the program once, before picocom was listening.
# Reset the board again a second after picocom opens, so the whole run is shown.
(sleep 1; st-flash reset > /dev/null 2>&1) &

sudo picocom -b 115200 --imap lfcrlf "$PORT" || true

# code size, after picocom is closed
make size PLATFORM=stm32
