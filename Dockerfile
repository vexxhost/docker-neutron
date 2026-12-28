# SPDX-FileCopyrightText: © 2025 VEXXHOST, Inc.
# SPDX-License-Identifier: GPL-3.0-or-later

FROM rust@sha256:6590ddf2e9f6a8a3a6e7d5af0f51f8c2634760e14a744ecbde8ab8023ad5fc0e AS ovsinit
WORKDIR /src
COPY --from=ovsinit-src / /src
RUN cargo install --path .

FROM ghcr.io/vexxhost/openvswitch-dev:branch-3.3@sha256:0eec19d1628d2f54592f74f04362a8ec7697e470aa6c7d56e11a971dcb24f267 AS ovs-dev

FROM ghcr.io/vexxhost/openstack-venv-builder:2023.1@sha256:52c43c34afc96c0586f04e9472cdb7091529ff5642fa0e5f144dfb8ff96dcc6d AS build
# Build the constrained ovs wheel with its optional native JSON parser.
RUN --mount=type=bind,from=ovs-dev,target=/ovs-dev \
    CPPFLAGS=-I/ovs-dev/usr/include LDFLAGS=-L/ovs-dev/usr/lib \
    uv pip install --no-cache --no-binary ovs --constraint /upper-constraints.txt ovs
ARG NEUTRON_VERSION=22.2.1+a8e.49.5
RUN \
  --mount=type=bind,from=neutron-vpnaas,source=/,target=/src/neutron-vpnaas,readwrite \
  --mount=type=bind,from=networking-baremetal,source=/,target=/src/networking-baremetal,readwrite \
  --mount=type=bind,from=neutron-policy-checks,source=/,target=/src/neutron-policy-checks,readwrite \
  --mount=type=bind,from=neutron-ovn-network-logging-parser,source=/,target=/src/neutron-ovn-network-logging-parser,readwrite <<EOF bash -xe
uv pip install \
    --constraint /upper-constraints.txt \
        "neutron==${NEUTRON_VERSION}" \
        /src/neutron-vpnaas \
        /src/networking-baremetal \
        /src/neutron-policy-checks \
        /src/neutron-ovn-network-logging-parser
EOF

FROM ghcr.io/vexxhost/python-base:2023.1@sha256:5cb8557bd45956281d85a80ba33de14ea484913664f4c26c5872ba041d4df21e
RUN \
    groupadd -g 42424 neutron && \
    useradd -u 42424 -g 42424 -M -d /var/lib/neutron -s /usr/sbin/nologin -c "Neutron User" neutron && \
    mkdir -p /etc/neutron /var/log/neutron /var/lib/neutron /var/cache/neutron && \
    chown -Rv neutron:neutron /etc/neutron /var/log/neutron /var/lib/neutron /var/cache/neutron
RUN <<EOF bash -xe
apt-get update -qq
apt-get install -qq -y --no-install-recommends \
    conntrack dnsmasq dnsmasq-utils ebtables ethtool haproxy iproute2 ipset iptables iputils-arping jq keepalived lshw openvswitch-switch python3-unbound strongswan uuid-runtime
apt-get clean
rm -rf /var/lib/apt/lists/*
EOF
COPY --from=ovsinit /usr/local/cargo/bin/ovsinit /usr/local/bin/ovsinit
COPY --from=build --link /var/lib/openstack /var/lib/openstack
RUN <<EOF /var/lib/openstack/bin/python
import sys
import ovs.json
import unbound

assert ovs.json.PARSER == ovs.json.PARSER_C
assert ovs._json.__file__.startswith(sys.prefix + "/")
EOF
