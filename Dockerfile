# SPDX-FileCopyrightText: © 2025 VEXXHOST, Inc.
# SPDX-License-Identifier: GPL-3.0-or-later

FROM rust@sha256:d8efef4176c256ac3b3a94cb964ce570e37906df5a818b4e8a0993a886b5932f AS ovsinit
WORKDIR /src
COPY --from=ovsinit-src / /src
RUN cargo install --path .

FROM ghcr.io/vexxhost/openvswitch-dev:branch-3.3@sha256:ee572a81956fc55ec91b4cce263d14d1caa27327b73eb276717f9d602763dfab AS ovs-dev

FROM ghcr.io/vexxhost/openstack-venv-builder:2024.1@sha256:b9209f3cced49b1f0b528c5699fb8829c4c683d26183c958e79dfb5e1cba437d AS build
# Build the constrained ovs wheel with its optional native JSON parser.
RUN --mount=type=bind,from=ovs-dev,target=/ovs-dev \
    CPPFLAGS=-I/ovs-dev/usr/include LDFLAGS=-L/ovs-dev/usr/lib \
    uv pip install --no-cache --no-binary ovs --constraint /upper-constraints.txt ovs
ARG NEUTRON_VERSION=24.2.2+a8e.34.5
RUN \
  --mount=type=bind,from=neutron-dynamic-routing,source=/,target=/src/neutron-dynamic-routing,readwrite \
  --mount=type=bind,from=neutron-vpnaas,source=/,target=/src/neutron-vpnaas,readwrite \
  --mount=type=bind,from=networking-baremetal,source=/,target=/src/networking-baremetal,readwrite \
  --mount=type=bind,from=networking-generic-switch,source=/,target=/src/networking-generic-switch,readwrite \
  --mount=type=bind,from=neutron-policy-checks,source=/,target=/src/neutron-policy-checks,readwrite \
  --mount=type=bind,from=neutron-ovn-network-logging-parser,source=/,target=/src/neutron-ovn-network-logging-parser,readwrite <<EOF bash -xe
uv pip install \
    --constraint /upper-constraints.txt \
        "neutron==${NEUTRON_VERSION}" \
        /src/neutron-dynamic-routing \
        /src/neutron-vpnaas \
        /src/networking-baremetal \
        /src/networking-generic-switch \
        /src/neutron-policy-checks \
        /src/neutron-ovn-network-logging-parser \
        pymemcache
EOF

FROM ghcr.io/vexxhost/python-base:2024.1@sha256:e8325a11a5f7987c0705a906108b98204b4f7fefaef837edec97bf0e4dc4c8a1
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
