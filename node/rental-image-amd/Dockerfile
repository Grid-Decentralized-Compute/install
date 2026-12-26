# The container a direct renter logs into on a host with an AMD card: Ubuntu with AMD's compute software (ROCm),
# Python, and SSH on port 2222. It is the twin of node/rental-image, which is for NVIDIA cards, and the node starts
# it with the same variables and the device files of its cards:
#
#   docker build -t grid-rental-amd node/rental-image-amd
#   GRID_DOCKER_IMAGE=grid-rental-amd
#
# ROCm 10.2 supports Radeon RX 7000 and RX 9000, Radeon PRO W7000, W6800 and V620, Radeon AI PRO R9000 and Instinct MI
# cards, but not the RX 7600 XT, PRO W7600 and PRO W7500. The host needs nothing of it, only the driver in its kernel.
# ROCm is 0.2 GB to download and 1.2 GB on disk, most of it a compiler: AMD's runtime needs it to build programs for the
# card it finds. AMD's own images begin at 9 GB.
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      openssh-server sudo ca-certificates curl git nano tmux htop \
      python3 python3-pip python3-venv \
 && rm -rf /var/lib/apt/lists/* \
 # The base image ships an "ubuntu" user on uid 1000; the renter's account replaces it.
 && (userdel -r ubuntu 2>/dev/null || true) \
 && mkdir -p /run/sshd \
 # Host keys are made per container at start, never baked into the image.
 && rm -f /etc/ssh/ssh_host_*

RUN mkdir -p /etc/apt/keyrings \
 && curl -fsSL https://stable.repo.amd.com/rocm/gpg/packages.gpg -o /etc/apt/keyrings/rocm.asc \
 && echo "090a4bf906822c5eb450ae8024b728b9281f2fccb0304641eb75018e4ec6a6dd  /etc/apt/keyrings/rocm.asc" | sha256sum --check --quiet \
 && echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/rocm.asc] https://stable.repo.amd.com/rocm/core/packages/ubuntu2404/ stable main" \
      > /etc/apt/sources.list.d/rocm.list \
 && apt-get update \
 # These packages ask for each other without a version, so every one of them is named with it.
 && apt-get install -y --no-install-recommends \
      amdrocm-runtime10.2=10.2.0-2 amdrocm-base10.2=10.2.0-2 amdrocm-llvm10.2=10.2.0-2 \
      amdrocm-sysdeps10.2=10.2.0-2 amdrocm-amdsmi10.2=10.2.0-2 \
      libstdc++-13-dev libgcc-13-dev \
 && rm -rf /var/lib/apt/lists/* \
 && echo /opt/rocm/core-10.2/lib > /etc/ld.so.conf.d/rocm.conf \
 && ldconfig
ENV PATH=$PATH:/opt/rocm/core-10.2/bin

COPY entrypoint.sh /usr/local/bin/grid-entrypoint
COPY gpu-check.py /usr/local/bin/gpu-check
RUN chmod 755 /usr/local/bin/grid-entrypoint /usr/local/bin/gpu-check

EXPOSE 2222
ENTRYPOINT ["/usr/local/bin/grid-entrypoint"]
