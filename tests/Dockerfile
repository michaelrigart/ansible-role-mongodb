ARG IMAGE
FROM ${IMAGE}
COPY requirements.txt /requirements.txt
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    systemd systemd-sysv python3 python3-venv iproute2 logrotate ca-certificates \
  && python3 -m venv /opt/ansible \
  && /opt/ansible/bin/pip install --no-cache-dir "$(grep '^ansible==' /requirements.txt)" \
  && rm -rf /var/lib/apt/lists/*
CMD ["/sbin/init"]
