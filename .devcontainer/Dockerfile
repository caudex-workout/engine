FROM node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f

ARG ZIG_VERSION=0.16.0

RUN apt-get update \
    && apt-get install --no-install-recommends -y \
      build-essential clang curl pkg-config sqlite3 libsqlite3-dev xz-utils \
    && curl --fail --silent --show-error --location \
      "https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz" \
      --output /tmp/zig.tar.xz \
    && echo "70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00  /tmp/zig.tar.xz" | sha256sum -c - \
    && mkdir -p /opt/zig \
    && tar -xJf /tmp/zig.tar.xz --strip-components=1 -C /opt/zig \
    && ln -s /opt/zig/zig /usr/local/bin/zig \
    && rm -f /tmp/zig.tar.xz \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*
