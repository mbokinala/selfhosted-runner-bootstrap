#!/bin/bash

set -euo pipefail

RUNNER_URL=""
RUNNER_TOKEN=""
RUNNER_NAME=""

usage() {
  cat >&2 <<'EOF'
Usage: sudo ./setup.sh --url <github_url> --token <runner_token> --name <runner_name>

Required arguments:
  --url    GitHub org/repo URL for the runner registration (e.g. https://github.com/org/repo)
  --token  Runner registration token
  --name   Runner name
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --url)
      RUNNER_URL="${2:-}"
      shift 2
      ;;
    --token)
      RUNNER_TOKEN="${2:-}"
      shift 2
      ;;
    --name)
      RUNNER_NAME="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown argument: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [[ -z "$RUNNER_URL" || -z "$RUNNER_TOKEN" || -z "$RUNNER_NAME" ]]; then
  echo "Error: missing required arguments." >&2
  usage
  exit 2
fi

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "Error: this script must be run as root (try: sudo $0)" >&2
  exit 1
fi

# Add Docker's official GPG key:
apt update
apt install ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

# Add the repository to Apt sources:
tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF

apt update

# Install Docker
apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

usermod -aG docker $USER

newgrp docker

# Install go
apt install golang

# Install runner software
mkdir actions-runner && cd actions-runner

curl -o actions-runner-osx-x64-2.331.0.tar.gz -L https://github.com/actions/runner/releases/download/v2.331.0/actions-runner-osx-x64-2.331.0.tar.gz

echo "0bcba2dd55eb429620f3184cebaa2e403e99dbf2b621e5858203c3aca3900878  actions-runner-osx-x64-2.331.0.tar.gz" | shasum -a 256 -c

tar xzf ./actions-runner-osx-x64-2.331.0.tar.gz

./config.sh --unattended --url "$RUNNER_URL" --token "$RUNNER_TOKEN" --name "$RUNNER_NAME"

./svc.sh install

./svc.sh start
