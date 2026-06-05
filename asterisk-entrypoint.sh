#!/bin/bash

# Fix permissions for Asterisk runtime dirs
chown -R asterisk:asterisk /var/run/asterisk || true
chown -R asterisk:asterisk /var/lib/asterisk || true
chown -R asterisk:asterisk /var/spool/asterisk || true

# Start Asterisk normally
exec /usr/sbin/asterisk -f