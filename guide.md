wires:
white - PA2
green - PA3
black - GND
red - disconnected

admin terminal:

```bash
usbipd list # show connected usb devices, we look for "ST-Link Debug, USB Mass Storage Device, USB Serial Device..." busid
usbipd attach --wsl --busid <ID> # to attach board to wsl
usbipd detach --busid <ID> # we use this before/after flashing because it sometimes doesnt work well
usbipd bind --busid <ID> # use if the status of board is not shared
```

wsl:

```bash
make PLATFORM=stm32 # build
make flash-stm32 PLATFORM=stm32 # flash
lsusb # make sure we see the board in usb list
ls /dev/ttyUSB* # idk what this does but if u see /dev/ttyUSB0 then it works
sudo picocom -b 115200 /dev/ttyUSB0 # to see test outputs. press black button to run. press ctrl+A, ctrl+X to exit
```
