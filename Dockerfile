# The OTP release, built on hexpm's Elixir image and run on slim Debian.
# The base pins the published image matching .tool-versions' 28.5.0.5.
FROM hexpm/elixir:1.19.5-erlang-28.5.0.5-debian-bookworm-20260824-slim AS build

RUN apt-get update -y && \
    apt-get install -y --no-install-recommends build-essential git curl ca-certificates && \
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y --no-install-recommends nodejs && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod
RUN mix local.hex --force && mix local.rebar --force

# Whole-context copy: Daedalus is a path dep, so a selective COPY
# buys little and breaks whenever the project list grows.
COPY . .

# The platform's own source, for the resident to read the code running
# her (brain #46): taken before anything is built into the tree, the
# code, its docs and its tests, never deps or build output (the
# .dockerignore keeps those out of the context too).
RUN mkdir -p /source && \
    cp -r --parents lib systems design screens config test priv/prompts priv/repo \
      sdk components client/src .claude-plugin mix.exs README.md CLAUDE.md /source/

RUN mix deps.get --only prod

# GIT_SHA: /health reports it and deploy detection runs SHA ancestry
# against it. Sources, in order: the build arg, the .git directory if the
# context carries one, else "dev", which the CMD below replaces at start
# when the platform names the commit (RENDER_GIT_COMMIT).
ARG GIT_SHA=""
RUN sha="$GIT_SHA"; \
    if [ -z "$sha" ] && [ -d .git ]; then sha="$(git rev-parse HEAD 2>/dev/null || true)"; fi; \
    echo "${sha:-dev}" > /app/GIT_SHA

# The client and its storybook ship inside the image under priv/static,
# built here rather than at deploy time, so the preview serves what the
# PR built.
RUN cd client && npm ci && npm run build && npm run build-storybook && \
    rm -rf ../priv/static/storybook && mv storybook-static ../priv/static/storybook

RUN mix compile && mix release --overwrite

# The truss daemon's releases (truss#3): Burrito cross-builds one binary
# per target from this Linux stage, darwin-arm64, darwin-x86_64,
# linux-x86_64 (WSL2) and linux-arm64, each with its ERTS, and
# truss/scripts/release.sh writes them with releases.json, their SHA-256s,
# which the app serves and the kit pins. Zig is Burrito's toolchain,
# pinned by version and hash; Burrito fetches each target's ERTS (and the
# Linux targets' musl runtime) from its build server while this stage
# runs, never at install or update. The stage builds on an x86_64 host.
FROM hexpm/elixir:1.19.5-erlang-28.5.0.5-debian-bookworm-20260824-slim AS truss

ARG ZIG_VERSION=0.16.0
ARG ZIG_SHA256=70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00
RUN apt-get update -y && \
    apt-get install -y --no-install-recommends curl ca-certificates xz-utils jq git && \
    rm -rf /var/lib/apt/lists/* && \
    curl -fsSL "https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz" -o /tmp/zig.tar.xz && \
    echo "${ZIG_SHA256}  /tmp/zig.tar.xz" | sha256sum -c - && \
    tar -xJf /tmp/zig.tar.xz -C /opt && rm /tmp/zig.tar.xz && \
    ln -s "/opt/zig-x86_64-linux-${ZIG_VERSION}/zig" /usr/local/bin/zig

WORKDIR /app
RUN mix local.hex --force && mix local.rebar --force
COPY components/truss_contract components/truss_contract
COPY components/daedalus components/daedalus
COPY truss truss
RUN sh truss/scripts/release.sh /truss-releases

FROM debian:bookworm-slim

# git is the records port's one binary (Oneiroi.SimaQian.Git): import,
# rebuild and the nightly backup all run it. This stage shipped without
# it until 2026-11-01, when the first real import answered 500 on
# `enoent`; the build stage had it, so nothing that ran there noticed.
# test/oneiroi/runtime_image_test.exs holds this list to every binary
# the code calls.
RUN apt-get update -y && \
    apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 ca-certificates git && \
    rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8 MIX_ENV=prod
WORKDIR /app
COPY --from=build /app/_build/prod/rel/oneiroi ./
COPY --from=build /app/GIT_SHA /app/GIT_SHA
COPY --from=build /source /app/source
ENV BRAIN_SOURCE_DIR=/app/source

# The daemon's releases, served at /setup/truss/<version>/<target>
# (truss#3), and the kit's pin of them, written by the same build: the
# source's truss/releases.json, all targets null, is replaced by the one
# that names these binaries.
COPY --from=truss /truss-releases /app/truss-releases
COPY --from=truss /truss-releases/releases.json /app/source/truss/releases.json
ENV TRUSS_RELEASE_DIR=/app/truss-releases

# Migrations run here, in the container's own start command, ahead of
# `start`, through `Oneiroi.Release.migrate`: a separate pre-deploy job
# is a second component whose environment goes stale the day a variable
# is added, and a migrator that fails stops the container before the
# health check answers, so the platform keeps the previous deployment
# serving. The first deploy ran without the `eval` line: the comment
# above described it and the command did not do it, so the application
# started against an unmigrated database and failed on the role its
# own migration creates. GIT_SHA is exported at start; a "dev" stamp
# yields to RENDER_GIT_COMMIT when the platform supplies one.
CMD ["/bin/sh", "-c", "sha=$(cat /app/GIT_SHA) && if [ \"$sha\" = dev ] && [ -n \"$RENDER_GIT_COMMIT\" ]; then sha=$RENDER_GIT_COMMIT; fi && /app/bin/oneiroi eval 'Oneiroi.Release.migrate()' && GIT_SHA=$sha exec /app/bin/oneiroi start"]
