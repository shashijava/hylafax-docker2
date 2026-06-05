#FROM --platform=linux/amd64 debian:buster
FROM debian:buster
ENV DEBIAN_FRONTEND=noninteractive

# Step 1 - Fix apt sources for archived Buster
RUN sed -i 's|deb.debian.org/debian|archive.debian.org/debian|g' /etc/apt/sources.list && \
    sed -i 's|security.debian.org|archive.debian.org/debian-security|g' /etc/apt/sources.list && \
    # sed -i 's/UNIX-RECVFROM:\/dev\/log,fork/UNIX-RECV:\/dev\/log/' ./syslog.conf && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99no-check-valid-until

# Step 2 - Install packages including syslog-ng (CRITICAL - faxq needs /dev/log)
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        hylafax-server \
        supervisor \
        busybox \
        socat \
        procps \
        cron \
        build-essential \
        libspandsp-dev \
        libtiff-tools \
        curl \
        netcat \
        ca-certificates && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Step 3 - Build iaxmodem
COPY config.guess /tmp/config.guess
RUN curl -L "https://sourceforge.net/projects/iaxmodem/files/iaxmodem/iaxmodem-1.3.5.tar.gz/download?use_mirror=autoselect" \
    -o /tmp/iaxmodem.tar.gz && \
    mkdir /tmp/iaxmodem-src && \
    tar -xzf /tmp/iaxmodem.tar.gz -C /tmp/iaxmodem-src --strip-components=1 && \
    cd /tmp/iaxmodem-src && \
    # Replace ALL copies of config.guess and config.sub anywhere in the tree
    find . -name config.guess -exec cp /tmp/config.guess {} \; && \
    find . -name config.sub -exec cp /tmp/config.guess {} \; && \
    find . -name config.guess -exec chmod +x {} \; && \
    find . -name config.sub -exec chmod +x {} \; && \
    ./configure && \
    make && \
    cp iaxmodem /usr/sbin/iaxmodem && \
    chmod +x /usr/sbin/iaxmodem && \
    rm -rf /tmp/iaxmodem-src /tmp/iaxmodem.tar.gz

# Step 4 - Create dirs, set permissions, clean stale sockets
RUN mkdir -p /etc/iaxmodem \
             /var/spool/hylafax/etc \
             /var/spool/hylafax/dev \
             /var/spool/hylafax/tmp \
             /var/spool/hylafax/recvq \
             /var/spool/hylafax/sendq \
             /var/spool/hylafax/doneq \
             /var/spool/hylafax/docq \
             /var/spool/hylafax/archive \
             /var/spool/hylafax/log \
             /var/spool/hylafax/client \
             /var/lock/hylafax \
             /var/log/supervisor && \
    printf 'localhost\n127.0.0.1\n172.16.0.0/255.240.0.0\n192.168.0.0/255.255.0.0\n10.0.0.0/255.0.0.0\n.*\n' \
        > /var/spool/hylafax/etc/hosts.hfaxd && \
    chown -R uucp:uucp /var/spool/hylafax && \
    chmod 600 /var/spool/hylafax/etc/hosts.hfaxd && \
    chmod 755 /var/spool/hylafax/etc && \
    chmod 755 /var/spool/hylafax

# Step 5 - Copy configs (fix: config.ttyIAX0 not ttyIAX0)
#COPY iaxmodem/config.ttyIAX0  /etc/iaxmodem/config.ttyIAX0
COPY iaxmodem/ttyIAX0          /etc/iaxmodem/ttyIAX0
COPY supervisord.conf          /etc/supervisor/supervisord.conf
COPY init-hylafax.sh           /usr/sbin/hylafax-init.sh
COPY hfaxd-wait.sh             /usr/local/bin/hfaxd-wait.sh
RUN chmod +x /usr/sbin/hylafax-init.sh \
             /usr/local/bin/hfaxd-wait.sh

EXPOSE 4559 4570/udp
CMD ["/usr/bin/supervisord", "-n", "-c", "/etc/supervisor/supervisord.conf"]