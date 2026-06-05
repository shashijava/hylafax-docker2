#!/bin/bash
echo "Initializing HylaFAX..."

# Correct ownership
chown -R uucp:uucp /var/spool/hylafax

# Required directories
mkdir -p /var/spool/hylafax/etc
mkdir -p /var/spool/hylafax/dev
mkdir -p /var/spool/hylafax/tmp
mkdir -p /var/spool/hylafax/recvq
mkdir -p /var/spool/hylafax/sendq
mkdir -p /var/spool/hylafax/doneq
mkdir -p /var/spool/hylafax/docq
mkdir -p /var/spool/hylafax/archive
mkdir -p /var/spool/hylafax/log
mkdir -p /var/lock
rm -f /var/spool/hylafax/client/*
rm -f /var/spool/hylafax/tmp/*

# Link ttyIAX0
if [ ! -e /var/spool/hylafax/dev/ttyIAX0 ]; then
    ln -sf /dev/ttyIAX0 /var/spool/hylafax/dev/ttyIAX0
fi

# Create hosts.hfaxd — REQUIRED or hfaxd denies all connections
if [ ! -f /var/spool/hylafax/etc/hosts.hfaxd ]; then
    echo "Creating hosts.hfaxd..."
    cat <<EOF > /var/spool/hylafax/etc/hosts.hfaxd
localhost
127.0.0.1
172.16.0.0/255.240.0.0
192.168.0.0/255.255.0.0
EOF
    chown uucp:uucp /var/spool/hylafax/etc/hosts.hfaxd
    chmod 600     /var/spool/hylafax/etc/hosts.hfaxd
fi

# Generate modem config
if [ ! -f /var/spool/hylafax/etc/config.ttyIAX0 ]; then
    echo "Creating config.ttyIAX0..."
    cat <<EOF > /var/spool/hylafax/etc/config.ttyIAX0
CountryCode:            1
AreaCode:               000
FAXNumber:              +10000000000
LongDistancePrefix:     1
InternationalPrefix:    011
DialStringRules:        etc/dialrules
ServerTracing:          1
SessionTracing:         11
RingsBeforeAnswer:      1
SpeakerVolume:          off
ModemType:              Class1
ModemRate:              19200
ModemFlowControl:       rtscts
EOF
fi

# Fix ownership on etc/ so hfaxd can read it
chown -R uucp:uucp /var/spool/hylafax/etc
chmod 755          /var/spool/hylafax/etc
chmod 600          /var/spool/hylafax/etc/hosts.hfaxd

echo "HylaFAX initialization complete."
