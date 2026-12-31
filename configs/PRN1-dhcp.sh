#!/bin/sh
# Make PRN1 announce itself as a printer (values matched by the ISE profiling policy)
sudo killall udhcpc
sudo udhcpc -i eth0 -b -x hostname:PRN-LAB -V LabPrinter
