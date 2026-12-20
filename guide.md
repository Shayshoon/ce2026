wires:
white - PA2
green - PA3
black - GND
red - disconnected

easiest way (admin powershell, once per session; open a wsl terminal first):

```powershell
.\board-auto.bat # attaches the st-link and the serial adapter to wsl and re-attaches them whenever they reconnect
```

then flash as often as you want from wsl, no detach/attach needed. close the two minimized "auto-attach" windows when done.

manual way, admin terminal:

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
sudo picocom -b 115200 --imap lfcrlf /dev/ttyUSB0 # to see test outputs. press black button to run. press ctrl+A, ctrl+X to exit
# --imap lfcrlf: the board ends lines with \n only; without it the output drifts to the right
# if picocom hangs at "noreset is: no..." the serial adapter is stuck. with board-auto.bat running:
usbipd.exe detach --hardware-id 067b:2303 # works from wsl too; the auto-attach window re-attaches it in a few seconds
```
