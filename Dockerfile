# SPDX-FileCopyrightText: © 2025 VEXXHOST, Inc.
# SPDX-License-Identifier: GPL-3.0-or-later

FROM rust@sha256:df62ac7989cb1de3fe91497ed50fdb5148534baafcb75bdabef0a5f7b965f7a2 AS ovsinit
WORKDIR /src
COPY --from=ovsinit-src / /src
RUN cargo install --path .

FROM ghcr.io/vexxhost/openvswitch-dev:branch-3.3@sha256:2d6407cda9f116921d24e44137f1d23757e1ed9fb50a2dd625badb66eedd2eb9 AS ovs-dev

FROM ghcr.io/vexxhost/openstack-venv-builder:2023.1@sha256:a6e3574d007b3be2702fd9a378e2f89c2c0cf67a710d839023f6d75e2e62ca0b AS build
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

FROM ghcr.io/vexxhost/python-base:2023.1@sha256:ac50fccabc8cbbe3d08af5ee818e1ea7a5220db58eb9d44018e52824f95552a7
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
