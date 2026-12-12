# SPDX-FileCopyrightText: © 2025 VEXXHOST, Inc.
# SPDX-License-Identifier: GPL-3.0-or-later

FROM ghcr.io/vexxhost/openstack-venv-builder:yoga@sha256:785521255fc51d2374f6b9b105745eb545e052bc865f9dc058adc180df03b74e AS build
RUN --mount=type=bind,from=neutron,source=/,target=/src/neutron,readwrite <<EOF bash -xe
# NOTE: keystonemiddleware===10.8.0 in the builder constraints requires
# PyJWT>=2.4.0, so bump the PyJWT pin to match.
sed -e '/^neutron==/d' \
    -e 's/^PyJWT===2.3.0$/PyJWT===2.4.0/' \
    -e '/^pyroute2/d' \
    /upper-constraints.txt > /tmp/upper-constraints.txt
grep -qx 'PyJWT===2.4.0' /tmp/upper-constraints.txt
echo 'pyroute2===0.6.10' >> /tmp/upper-constraints.txt
uv pip install \
    --constraint /tmp/upper-constraints.txt \
        /src/neutron \
        pymemcache \
        pyroute2
EOF

FROM ghcr.io/vexxhost/python-base:zed@sha256:3ab1ecf8a5f88245e1941f529685105dd3b812c0cd58d164620bf0ea0aac0601
RUN \
    groupadd -g 42424 neutron && \
    useradd -u 42424 -g 42424 -M -d /var/lib/neutron -s /usr/sbin/nologin -c "Neutron User" neutron && \
    mkdir -p /etc/neutron /var/log/neutron /var/lib/neutron /var/cache/neutron && \
    chown -Rv neutron:neutron /etc/neutron /var/log/neutron /var/lib/neutron /var/cache/neutron
RUN <<EOF bash -xe
apt-get update -qq
apt-get install -qq -y --no-install-recommends \
    conntrack dnsmasq dnsmasq-utils ebtables ethtool haproxy iproute2 ipset iptables iputils-arping jq keepalived lshw openvswitch-switch python3-openvswitch python3-unbound strongswan uuid-runtime
apt-get clean
rm -rf /var/lib/apt/lists/*
EOF
COPY --from=build --link /var/lib/openstack /var/lib/openstack
RUN <<EOF bash -xe
# The venv's pinned ovs package shadows Ubuntu's compiled JSON parser.
ln -s /usr/lib/python3/dist-packages/ovs/_json*.so /var/lib/openstack/lib/python*/site-packages/ovs/
/var/lib/openstack/bin/python -c 'import ovs.json, unbound; assert ovs.json.PARSER == ovs.json.PARSER_C'
EOF
