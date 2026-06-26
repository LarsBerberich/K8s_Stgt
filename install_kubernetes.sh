
#!/bin/bash
#
# ============================================================================
# Raspberry Pi OS Kubernetes Worker Node Setup Script
# ============================================================================
# Usage: ./setup-k8s-worker.sh --token <TOKEN> --api-server-url <URL> [--node-name <NAME>]
#
# This script configures a Raspberry Pi as a Kubernetes worker node using kubeadm
# with containerd as the container runtime.
#
# Prerequisites:
#   - Raspberry Pi OS (Bookworm or Bullseye) installed and updated
#   - Network connectivity to the Kubernetes control plane
#   - Token from 'kubeadm token create --print-join-command' on control node
#
# ============================================================================

set -euo pipefail  # Exit on error, undefined vars, pipe failures

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored messages
print_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_step() {
    echo -e "\n${BLUE}=== Step: $1 ===${NC}\n"
}

# Parse command line arguments
TOKEN=""
API_SERVER_URL=""
NODE_NAME=""
KUBE_VERSION="v1.35"  # Default Kubernetes version

while [[ $# -gt 0 ]]; do
    case $1 in
        --token)
            TOKEN="$2"
            shift 2
            ;;
        --api-server-url)
            API_SERVER_URL="$2"
            shift 2
            ;;
        --node-name)
            NODE_NAME="$2"
            shift 2
            ;;
        --kube-version)
            KUBE_VERSION="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 --token <TOKEN> --api-server-url <URL> [--node-name <NAME>] [--kube-version <VERSION>]"
            echo ""
            echo "Required:"
            echo "  --token              The kubeadm join token from control plane"
            echo "  --api-server-url     Kubernetes API server URL (e.g., https://192.168.1.10:6443)"
            echo ""
            echo "Optional:"
            echo "  --node-name          Custom node name (default: rpi-worker-<hostname>)"
            echo "  --kube-version       Kubernetes version (default: v1.29)"
            exit 1
            ;;
        *)
            print_error "Unknown option: $1"
            exit 1
            ;;
    esac
done

# Validate required parameters
if [ -z "$TOKEN" ]; then
    print_error "Token is required. Use --token <TOKEN>"
    exit 1
fi

if [ -z "$API_SERVER_URL" ]; then
    print_error "API server URL is required. Use --api-server-url <URL>"
    exit 1
fi

# Set default node name if not provided
if [ -z "$NODE_NAME" ]; then
    NODE_NAME="rpi-worker-$(hostname)"
fi

print_info "Starting Kubernetes Worker Node Setup for: $NODE_NAME"
print_info "Kubernetes Version: $KUBE_VERSION"
print_info "Token: ${TOKEN:0:10}..."
print_info "API Server URL: $API_SERVER_URL"

# ============================================================================
# STEP 1: Update System Packages
# ============================================================================
print_step "Updating system packages"

print_info "Updating apt package lists..."
sudo apt-get update -qq || { print_error "Failed to update apt"; exit 1; }

print_info "Upgrading installed packages..."
sudo apt-get upgrade -y -qq || true

# ============================================================================
# STEP 2: Disable Swap (Required by kubeadm)
# ============================================================================
print_step "Disabling swap memory"

print_info "Checking for active swap..."
if sudo swapon --show | grep -q .; then
    print_warn "Swap is currently enabled. Disabling it now..."
    
    # Disable swap immediately
    sudo swapoff -a
    
    # Remove swap from fstab to prevent re-enabling on boot
    if [ -f /etc/fstab ]; then
        sudo sed -i '/swap/d' /etc/fstab 2>/dev/null || true
        print_info "Removed swap entries from /etc/fstab"
    fi
    
    # Also check for zram or other swap configurations
    ## FAB ==> Doesn't work /!\
    ##OLD:
    #if grep -qE 'zram|zswap' /etc/rc.local 2>/dev/null; then
    #    sudo sed -i '/zram/d' /etc/rc.local 2>/dev/null || true
    #fi
    #NEW:
    sudo systemctl stop systemd-zram-setup@zram0.service
    sudo systemctl mask systemd-zram-setup@zram0.service
else
    print_info "Swap is already disabled"
fi

# ============================================================================
# STEP 3: Install Required Dependencies
# ============================================================================
print_step "Installing required dependencies"

sudo apt-get install -y -qq \
    curl \
    ca-certificates \
    lsb-release \
    jq || { print_error "Failed to install dependencies"; exit 1; }

# ============================================================================
# STEP 4: Configure Boot Parameters for Cgroup Support
# ============================================================================
print_step "Configuring boot parameters"

# Check if we're on Raspberry Pi OS (check for cmdline.txt location)
if [ -f "/boot/firmware/cmdline.txt" ]; then
    CMDLINE_FILE="/boot/firmware/cmdline.txt"
elif [ -f "/boot/cmdline.txt" ]; then
    CMDLINE_FILE="/boot/cmdline.txt"
else
    print_error "Could not find cmdline.txt file. Please check your Raspberry Pi OS installation."
    exit 1
fi

# Backup original cmdline.txt
sudo cp "$CMDLINE_FILE" "${CMDLINE_FILE}.backup.$(date +%Y%m%d%H%M%S)"
print_info "Backed up $CMDLINE_FILE to ${CMDLINE_FILE}.backup.*"

# Add cgroup parameters to cmdline.txt (append at the end)
if ! grep -q "cgroup_enable=cpuset cgroup_memory=1 cgroup_enable=memory" "$CMDLINE_FILE"; then
    sudo sed -i 's/$/ cgroup_enable=cpuset cgroup_memory=1 cgroup_enable=memory/' "$CMDLINE_FILE"
    print_info "Added cgroup parameters to $CMDLINE_FILE"
else
    print_info "Cgroup parameters already present in $CMDLINE_FILE"
fi

# ============================================================================
# STEP 5: Enable Required Kernel Modules
# ============================================================================
print_step "Enabling required kernel modules"

# Create modprobe configuration for persistent module loading
cat <<EOF | sudo tee /etc/modules-load.d/k8s.conf > /dev/null
br_netfilter
EOF

# Load the modules immediately
sudo modprobe br_netfilter || print_warn "Failed to load br_netfilter module"

print_info "Kernel modules loaded successfully"

# ============================================================================
# STEP 6: Configure Sysctl Settings for Bridge Networking
# ============================================================================
print_step "Configuring sysctl settings"

cat <<EOF | sudo tee /etc/sysctl.d/99-kubernetes-cri.conf > /dev/null
net.bridge.bridge-nf-call-iptables  = 1
net.ipv4.ip_forward                 = 1
EOF

# Apply sysctl settings immediately
sudo sysctl --system || true

print_info "Sysctl settings applied successfully"

# FAB /!\ Maybe reboot at this point?

# ============================================================================
# STEP 7: Install and Configure Containerd (Preferred for Kubernetes)
# ============================================================================
print_step "Installing and configuring containerd"

# Add Docker GPG key and repository
curl -fsSL https://download.docker.com/linux/raspbian/gpg | sudo gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg || { print_error "Failed to add Docker GPG key"; exit 1; }

echo "deb [arch=armhf signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] \
https://download.docker.com/linux/raspbian $(lsb_release -cs) stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null || true

# Update and install containerd
sudo apt-get update -qq || true
sudo apt-get install -y -qq containerd.io || { print_error "Failed to install containerd"; exit 1; }

# Configure containerd with systemd cgroup driver (required for kubeadm)
sudo mkdir -p /etc/containerd
containerd config default | sudo tee /etc/containerd/config.toml > /dev/null

# Modify containerd config to use systemd cgroups
sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml

# Restart containerd service
sudo systemctl daemon-reload
sudo systemctl restart containerd || print_warn "Failed to restart containerd"
sudo systemctl enable containerd

print_info "Containerd installed and configured successfully"

# ============================================================================
# STEP 8: Install Kubernetes Components (kubelet, kubeadm, kubectl)
# ============================================================================
print_step "Installing Kubernetes components"

# Add Kubernetes repository
curl -fsSL https://pkgs.k8s.io/core:/stable:${KUBE_VERSION%/}/deb/Release.key | sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg || { print_error "Failed to add Kubernetes GPG key"; exit 1; }

echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] \
https://pkgs.k8s.io/core:/stable:${KUBE_VERSION%/}/deb/ /" | sudo tee /etc/apt/sources.list.d/kubernetes.list > /dev/null || true

# Update and install Kubernetes components
sudo apt-get update -qq || true
sudo apt-get install -y -qq kubelet kubeadm kubectl || { print_error "Failed to install Kubernetes components"; exit 1; }

print_info "Kubernetes components installed successfully"

# ============================================================================
# STEP 9: Configure Kubelet with Containerd Runtime
# ============================================================================
print_step "Configuring kubelet"

cat <<EOF | sudo tee /etc/default/kubelet > /dev/null
KUBELET_EXTRA_ARGS='--node-ip=$(hostname -I | awk "{print \$1}") --container-runtime-endpoint=unix:///run/containerd/containerd.sock'
EOF

# Restart kubelet service
sudo systemctl daemon-reload
sudo systemctl restart kubelet || print_warn "Failed to restart kubelet"
sudo systemctl enable kubelet

print_info "Kubelet configured successfully"

# ============================================================================
# STEP 10: Join the Node to the Kubernetes Cluster
# ============================================================================
print_step "Joining node to Kubernetes cluster"

# Get the IP address of this node for kubeadm join
NODE_IP=$(hostname -I | awk '{print $1}')
print_info "Node IP Address: $NODE_IP"

# Construct the kubeadm join command with CA certificate hash
# The hash is required for secure token verification
CA_CERT_HASH=""

# Try to get the hash from the API server (may not always work)
if curl -sk "$API_SERVER_URL" 2>/dev/null | grep -q "caCertHash"; then
    CA_CERT_HASH=$(curl -sk "$API_SERVER_URL" 2>/dev/null | grep -oP 'caCertHash: \K[a-f0-9]{64}' || echo "")
fi

# If we couldn't get the hash, provide instructions to user
if [ -z "$CA_CERT_HASH" ]; then
    print_warn "Could not auto-detect CA certificate hash from API server."
    print_info ""
    print_info "Please run this command on your control plane node:"
    print_info "  kubeadm token create --print-join-command"
    print_info ""
    print_info "Then use the output to join this node manually."
    print_warn ""
fi

# Execute the join command
if [ -n "$CA_CERT_HASH" ]; then
    print_info "Joining with CA certificate hash..."
    sudo kubeadm join $API_SERVER_URL --token $TOKEN \
        --discovery-token-ca-cert-hash sha256:$CA_CERT_HASH \
        --node-name $NODE_NAME || { print_error "Failed to join cluster"; exit 1; }
else
    # Fallback: try without hash (may work in some cases)
    print_info "Joining without CA certificate hash (fallback mode)..."
    sudo kubeadm join $API_SERVER_URL --token $TOKEN \
        --node-name $NODE_NAME || { print_error "Failed to join cluster"; exit 1; }
fi

# ============================================================================
# STEP 11: Verify Node Status
# ============================================================================
print_step "Verifying node registration"

sleep 5

# Check if kubeconfig exists and get nodes
if [ -f "/etc/kubernetes/kubelet.conf" ]; then
    print_info "Checking node status..."
    
    # Try to get nodes using the kubelet config
    NODE_STATUS=$(sudo kubectl get nodes --kubeconfig /etc/kubernetes/kubelet.conf 2>/dev/null | grep "$NODE_NAME" || echo "")
    
    if [ -n "$NODE_STATUS" ]; then
        print_info ""
        print_info "=========================================="
        print_info "SUCCESS! Node Registered Successfully!"
        print_info "=========================================="
        print_info ""
        sudo kubectl get nodes --kubeconfig /etc/kubernetes/kubelet.conf || true
    else
        print_warn "Node may still be joining. Check status with:"
        print_info "  sudo kubectl get nodes --kubeconfig /etc/kubernetes/kubelet.conf"
    fi
else
    print_warn "Kubeconfig not found yet. Node may still be joining."
    print_info "Please wait a few moments and check manually:"
    print_info "  sudo kubectl get nodes --kubeconfig /etc/kubernetes/kubelet.conf"
fi

# ============================================================================
# STEP 12: Final Status Summary
# ============================================================================
print_info ""
print_info "=========================================="
print_info "Setup Complete!"
print_info "=========================================="
print_info "Node Name: $NODE_NAME"
print_info "API Server: $API_SERVER_URL"
print_info "Kubernetes Version: $KUBE_VERSION"
print_info "Container Runtime: containerd (systemd cgroups)"
print_info ""
print_info "To verify node status, run:"
print_info "  sudo kubectl get nodes --kubeconfig /etc/kubernetes/kubelet.conf"
print_info ""
print_info "To view node details, run:"
print_info "  sudo kubectl describe node $NODE_NAME --kubeconfig /etc/kubernetes/kubelet.conf"
print_info ""
print_info "Troubleshooting:"
print_info "  - Check kubelet logs: sudo journalctl -u kubelet -f"
print_info "  - Check containerd status: sudo systemctl status containerd"
print_info "  - Verify network connectivity to API server"
print_info ""

exit 0
```

## Usage Instructions

### Basic Usage
```bash
chmod +x setup-k8s-worker.sh
./setup-k8s-worker.sh --token <TOKEN> --api-server-url https://<CONTROL-PLANE-IP>:6443
```

### With Custom Node Name and Version
```bash
./setup-k8s-worker.sh \
    --token abcdef.0123456789abcdef \
    --api-server-url https://192.168.1.10:6443 \
    --node-name rpi-worker-01 \
    --kube-version v1.29
```

### Getting the Join Token from Control Plane
On your Kubernetes control plane node, run:
```bash
# Generate a new token and get the full join command
kubeadm token create --print-join-command

# Or use an existing token (if you already have one)
kubeadm token create --ttl 24h

