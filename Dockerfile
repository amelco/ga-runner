FROM ghcr.io/actions/actions-runner:2.338.2@sha256:6d0b2d80d80f143f77dcb676e50920100bbb547e39e883454d57f45ab8c31300

USER root
RUN curl -fsSL https://aka.ms/InstallAzureCLIDeb | bash \
    && az bicep install \
    && install -m 0755 /root/.azure/bin/bicep /usr/local/bin/bicep \
    && rm -rf /var/lib/apt/lists/*

ENV VSTEST_ARTIFACTS_BASE_DIRECTORY=/tmp
COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/entrypoint
ENTRYPOINT ["/usr/local/bin/entrypoint"]
