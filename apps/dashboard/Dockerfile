# Build from the repository root, because the web app uses packages/:
#   docker build -f apps/dashboard/Dockerfile -t iam-dashboard .
# or run `docker compose build` in apps/dashboard.

# The web app is the same for every CPU, so it is built once, on the CPU of the
# computer that builds. Flutter comes from git because its ready-made Linux
# archives exist only for x64.
FROM --platform=$BUILDPLATFORM debian:trixie-20261218-slim AS web
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    brotli ca-certificates curl git unzip \
  && rm -rf /var/lib/apt/lists/*
ENV PATH=/opt/flutter/bin:$PATH
WORKDIR /src
COPY .fvmrc ./
RUN version=$(sed -n 's/.*"flutter": *"\([^"]*\)".*/\1/p' .fvmrc) \
  && git clone --depth 1 --branch "$version" \
    https://github.com/flutter/flutter.git /opt/flutter \
  && flutter precache --web

# Only the files `pub get` reads, so a code change does not download again.
COPY packages/remote_in_app_messaging/pubspec.yaml packages/remote_in_app_messaging/
COPY apps/dashboard/shared/pubspec.yaml apps/dashboard/shared/
COPY apps/dashboard/app/pubspec.yaml apps/dashboard/app/pubspec.lock apps/dashboard/app/
RUN cd apps/dashboard/app && flutter pub get --enforce-lockfile

COPY packages/remote_in_app_messaging packages/remote_in_app_messaging
COPY apps/dashboard/shared apps/dashboard/shared
COPY apps/dashboard/app apps/dashboard/app
COPY apps/dashboard/tool apps/dashboard/tool
RUN apps/dashboard/tool/build.sh web


# Keep this at the Dart version that comes with the Flutter in .fvmrc.
# Runs on the CPU the image is for, through emulation if needed: with
# --target-arch, Dart 3.14 still puts the builder's own runtime into bin/.
FROM dart:3.14.0 AS server
WORKDIR /src/apps/dashboard
COPY apps/dashboard/shared/pubspec.yaml shared/
COPY apps/dashboard/server/pubspec.yaml apps/dashboard/server/pubspec.lock server/
RUN cd server && dart pub get --enforce-lockfile

COPY apps/dashboard/shared shared
COPY apps/dashboard/server server
COPY apps/dashboard/tool tool
RUN tool/build.sh server \
  && dist/bin/iam_dashboard help \
  && mkdir /data


# Has the C library, root certificates and a user without rights (65532), and
# no shell. The digest covers amd64 and arm64. To update it, take the digest of
# gcr.io/distroless/base-debian13:nonroot.
FROM gcr.io/distroless/base-debian13@sha256:90ec1ffea069bc956aefca8e868eaf22db7126950e25fc63913c07a5c518ec75
COPY --from=server /src/apps/dashboard/dist /app
COPY --from=web /src/apps/dashboard/dist/web /app/web
COPY --from=server --chown=65532:65532 --chmod=700 /data /data
ENV PATH=/app/bin IAM_HOST=0.0.0.0 IAM_DATA_DIR=/data
USER 65532:65532
VOLUME /data
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s \
  CMD ["iam_dashboard", "healthcheck"]
ENTRYPOINT ["iam_dashboard"]
CMD ["serve"]
