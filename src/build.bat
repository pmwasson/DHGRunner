:: Run from src. The build directory is not in git: make it in a fresh clone
if not exist ..\build mkdir ..\build
cd ..\build

::---------------------------------------------------------------------------
:: Export animation frames
::---------------------------------------------------------------------------
python3 ..\tools\exportPoses.py > poseData.asm  || exit
python3 ..\tools\font.py --asm > fontData.asm   || exit
python3 ..\tools\exportLevels.py > levelData.asm || exit

::---------------------------------------------------------------------------
:: Compile code
::   Assemble twice: 1 to generate listing, 2 to generate object
::---------------------------------------------------------------------------
ca65 -I ..\src -I ..\build -t apple2 ..\src\game.asm -l game.dis -o game.o || exit
cl65 --asm-include-dir ..\src --asm-include-dir ..\build -t apple2 -u __EXEHDR__ ..\src\game.asm apple2.lib -o runner.apple2 -C ..\src\start6000.cfg || exit

::---------------------------------------------------------------------------
:: Build disk
::---------------------------------------------------------------------------

:: Start with a blank prodos disk
copy ..\disk\template_prodos.dsk dhgrunner.dsk  || exit

:: runner.system (cc65's loader) loads and runs the binary "runner"
ac-windows -p  dhgrunner.dsk runner.system sys < C:\cc65\target\apple2\util\loader.system || exit
ac-windows -as dhgrunner.dsk runner bin < runner.apple2  || exit

:: Throw on basic
ac-windows -p  dhgrunner.dsk basic.system sys < ..\disk\BASIC.SYSTEM  || exit

:: Copy results out of the build directory
copy dhgrunner.dsk ..\disk || exit

::---------------------------------------------------------------------------
:: Test on emulator
::---------------------------------------------------------------------------

Applewin -no-printscreen-dlg -d1 dhgrunner.dsk
