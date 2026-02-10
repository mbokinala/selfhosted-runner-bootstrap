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

# We need a non-root user for the runner configuration step. GitHub's runner
# config writes per-user state and should not be executed as root.
RUNNER_USER="${SUDO_USER:-}"
if [[ -z "${RUNNER_USER}" || "${RUNNER_USER}" == "root" ]]; then
  echo "Error: no non-root invoking user detected. Run this via sudo from your normal user, e.g.:" >&2
  echo "  sudo -E ./setup.sh --url ... --token ... --name ..." >&2
  exit 1
fi

runner_exec() {
  # Run a bash command string as the non-root runner user.
  local cmd="$1"
  if command -v runuser >/dev/null 2>&1; then
    runuser -u "${RUNNER_USER}" -- bash -lc "${cmd}"
  else
    su -s /bin/bash "${RUNNER_USER}" -c "${cmd}"
  fi
}

RUNNER_HOME="$(getent passwd "${RUNNER_USER}" | cut -d: -f6)"
if [[ -z "${RUNNER_HOME}" || ! -d "${RUNNER_HOME}" ]]; then
  echo "Error: could not determine home directory for user: ${RUNNER_USER}" >&2
  exit 1
fi

RUNNER_DIR="${RUNNER_HOME}/actions-runner"

# Add Docker's official GPG key:
apt update
apt install -y ca-certificates curl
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

#
# Avoid `newgrp docker` here:
# - `newgrp` starts a new shell and is not reliable in non-interactive scripts (can block/break execution).
# - Group membership changes don't apply to the *current* process tree anyway; they require a new login session.
#
# Root can access Docker without being in the `docker` group; add the invoking sudo user (if any) for future shells.
if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
  usermod -aG docker "${SUDO_USER}"
  echo "Added ${SUDO_USER} to the docker group. Re-login is required for this to take effect." >&2
else
  echo "Skipping docker-group membership update (no non-root SUDO_USER detected)." >&2
fi

# Install go
apt install -y golang

# Install runner software
install -d -m 0755 -o "${RUNNER_USER}" -g "${RUNNER_USER}" "${RUNNER_DIR}"
cd "${RUNNER_DIR}"

curl -o actions-runner-osx-x64-2.331.0.tar.gz -L https://github.com/actions/runner/releases/download/v2.331.0/actions-runner-osx-x64-2.331.0.tar.gz

echo "0bcba2dd55eb429620f3184cebaa2e403e99dbf2b621e5858203c3aca3900878  actions-runner-osx-x64-2.331.0.tar.gz" | shasum -a 256 -c

tar xzf ./actions-runner-osx-x64-2.331.0.tar.gz

chown -R "${RUNNER_USER}:${RUNNER_USER}" "${RUNNER_DIR}"

# Run config as the regular user, not as root.
CONFIG_ARGS=(--unattended --url "$RUNNER_URL" --token "$RUNNER_TOKEN" --name "$RUNNER_NAME")
runner_exec "cd $(printf %q "${RUNNER_DIR}") && ./config.sh $(printf '%q ' "${CONFIG_ARGS[@]}")"

./svc.sh install

./svc.sh start

echo "Succesfully started service"
