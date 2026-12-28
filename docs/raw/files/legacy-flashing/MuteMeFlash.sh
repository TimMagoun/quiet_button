#!/bin/bash
echo 'Welcome to the MuteMe Firmware Updater script'
echo 'This tool helps to resolve USB issues that you may be having with your MuteMe'
echo 'Press any key to continue...'
read b
curl -o micronucleus 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/micronucleus?v=1656664058'
chmod +x micronucleus
clear
echo 'we are going to update your device with firmware Version B'
echo 'PLEASE UNPLUG YOUR MUTEME'
echo 'Press any key to continue...'
read b
curl -o 02XXstable.ino.hex 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/2XX.hex?v=1656663941'
clear
./micronucleus --run 02XXstable.ino.hex
rm 02XXstable.ino.hex
echo 'Press any key to continue...'
read b

rm micronucleus

clear

echo 'Please Make Sure that the MuteMe Software/App is running then press Enter..'
read b

echo 'Please test your device...if your device connects we will try a few more tests'
read b

clear

echo 'Please do a few tests in which you rapidly press the button over about a 10 second period'
read b

echo 'If the LEDs go dim for more than 1 second then lets try the next version of firmware'
read b

echo 'Depending on your computer different versions of the firmware may work better....press Enter'
read b

echo 'if the device not changing color quickly, device going dim, device being less responsive, flickering LED lights we will proceed with alternate firmware'
read b

clear

echo 'If the device is working as it should then exit the terminal now or press CONTROL + C'
read b

clear

echo 'Press CONTROL + C if MuteMe is working well with the Version B firmware'
read b


echo 'You have decided to proceed and flash alternate firmware...this firmware is may  help resolve issues for some users'
read b
clear
echo 'You about to flash alternate firmware...'
read b
clear
echo 'Welcome to MuteMe Updater Version A firmware'
echo 'Press any key to continue...'
read b
curl -o micronucleus 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/micronucleus?v=1656664058'
chmod +x micronucleus
clear
echo 'we are going to update your device with different firmware version A'
echo 'PLEASE UNPLUG YOUR MUTEME'
echo 'Press any key to continue...'
read b
curl -o 01XXstable.ino.hex 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/1XX.hex?v=1656663941'
clear
./micronucleus --run 01XXstable.ino.hex
rm 01XXstable.ino.hex
echo 'Press any key to continue...'
read b

rm micronucleus

clear

echo 'Please Make Sure that the MuteMe Software/App is running'
read b

echo 'Please test your device...if your device connects we will try a few more tests'
read b

clear

echo 'Please do a few tests in which you rapidly press the button over about a 10 second period'
read b

echo 'If the LEDs go dim for more than 1 second then lets try the next version of firmware'
read b

echo 'if the device not changing color quickly, device going dim, device being less responsive, flickering LED lights we will proceed with alternate firmware'
read b

clear

echo 'If the device is working as it should then exit the terminal now or press CONTROL + C'
read b


echo 'You have decided to proceed and flash alternate firmware...this firmware is may  help resolve issues for some users'
read b
clear
echo 'You about to flash alternate firmware...'
read b

echo 'Welcome to MuteMe Updater Version C firmware'
echo 'Press any key to continue...'
read b
curl -o micronucleus 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/micronucleus?v=1656664058'
chmod +x micronucleus
clear
echo 'we are going to update your device with different firmware version C'
echo 'PLEASE UNPLUG YOUR MUTEME'
echo 'Press any key to continue...'
read b
curl -o 03XXstable.ino.hex 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/3XX.hex?v=1656663941'
clear
./micronucleus --run 03XXstable.ino.hex
rm 03XXstable.ino.hex
echo 'Press any key to continue...'
read b

rm micronucleus

clear

echo 'Please Make Sure that the MuteMe Software/App is running'
read b

echo 'Please test your device...if your device connects we will try a few more tests'
read b

clear

echo 'Please do a few tests in which you rapidly press the button over about a 10 second period'
read b

echo 'If the LEDs go dim for more than 1 second then lets try the next version of firmware'
read b

echo 'if the device not changing color quickly, device going dim, device being less responsive, flickering LED lights we will proceed with alternate firmware'
read b

clear

echo 'If the device is working as it should then exit the terminal now or press CONTROL + C'
read b


echo 'You have decided to proceed and flash alternate firmware...this firmware is may  help resolve issues for some users'
read b
clear
echo 'You about to flash alternate firmware...'
read b
clear
echo 'Welcome to MuteMe Updater Version D firmware'
echo 'Press any key to continue...'
read b
curl -o micronucleus 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/micronucleus?v=1656664058'
chmod +x micronucleus
clear
echo 'we are going to update your device with different firmware version D'
echo 'PLEASE UNPLUG YOUR MUTEME'
echo 'Press any key to continue...'
read b
curl -o 04XXstable.ino.hex 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/4XX.hex?v=1656663941'
clear
./micronucleus --run 04XXstable.ino.hex
rm 04XXstable.ino.hex
echo 'Press any key to continue...'
read b

rm micronucleus

clear

echo 'Please Make Sure that the MuteMe Software/App is running'
read b

echo 'Please test your device...if your device connects we will try a few more tests'
read b

clear

echo 'Please do a few tests in which you rapidly press the button over about a 10 second period'
read b

echo 'If the LEDs go dim for more than 1 second then lets try the next version of firmware'
read b

echo 'if the device not changing color quickly, device going dim, device being less responsive, flickering LED lights we will proceed with alternate firmware'
read b

clear

echo 'If the device is working as it should then exit the terminal now or press CONTROL + C'
read b


echo 'You have decided to proceed and flash alternate firmware...this firmware is may  help resolve issues for some users'
read b
clear
echo 'You about to flash alternate firmware...'
read b

echo 'Welcome to MuteMe Updater Version E firmware'
echo 'Press any key to continue...'
read b
curl -o micronucleus 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/micronucleus?v=1656664058'
chmod +x micronucleus
clear
echo 'we are going to update your device with different firmware version E'
echo 'PLEASE UNPLUG YOUR MUTEME'
echo 'Press any key to continue...'
read b
curl -o 05XXstable.ino.hex 'https://cdn.shopify.com/s/files/1/0522/8127/8617/files/5XX.hex?v=1656663941'
clear
./micronucleus --run 05XXstable.ino.hex
rm 05XXstable.ino.hex
echo 'Press any key to continue...'
read b

rm micronucleus

clear

echo 'Please Make Sure that the MuteMe Software/App is running'
read b

echo 'Please test your device...if your device connects we will try a few more tests'
read b

clear

echo 'Please do a few tests in which you rapidly press the button over about a 10 second period'
read b

echo 'If the LEDs go dim for more than 1 second then lets try the next version of firmware'
read b

echo 'if the device not changing color quickly, device going dim, device being less responsive, flickering LED lights we will proceed with alternate firmware'
read b

clear

echo 'If the device is working as it should then exit the terminal now or press CONTROL + C'
read b


clear

echo 'If none of the five different firmware versions worked for you please contract our support team by going to muteme.com or email at support@muteme.com'
read b


