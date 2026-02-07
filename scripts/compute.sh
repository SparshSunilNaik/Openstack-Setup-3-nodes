#!/bin/bash
# ============================================================================
# OpenStack Yoga - Compute Node Installation Script
# ============================================================================
# This script automates the installation and configuration of OpenStack Yoga
# compute services on the compute node, based on the provided installation manuals.
#
# Services installed:
#   - KVM / QEMU / Libvirt
#   - Nova Compute
#   - Neutron OVS Agent
#   - Open vSwitch
#
# Prerequisites:
#   - Ubuntu 20.04/22.04 LTS
#   - Root privileges
#   - Network connectivity to controller node
#   - cluster.env properly configured
#   - Controller node must be configured first
#   - Hardware virtualization support (Intel VT-x / AMD-V)
#
# Usage:
#   1. Edit configs/cluster.env with your values
#   2. Run: sudo ./compute.sh
# ============================================================================

set -euo pipefail

# ============================================================================
# INITIALIZATION
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARENT_DIR="$(dirname "$SCRIPT_DIR")"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="${PARENT_DIR}/logs/compute-${TIMESTAMP}.log"
TEMPLATE_DIR="${PARENT_DIR}/templates"
CONFIG_FILE="${PARENT_DIR}/configs/cluster.env"

# Create logs directory if it doesn't exist
mkdir -p "${PARENT_DIR}/logs"

# Redirect all output to log file while also displaying on console
exec > >(tee -a "$LOG_FILE") 2>&1

echo "============================================================================"
echo "OpenStack Yoga Compute Node Installation"
echo "Started: $(date)"
echo "Log file: ${LOG_FILE}"
echo "============================================================================"

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

log_info() {
    echo "[INFO] $(date '+%Y-%m-%d %H:%M:%S') - $1"
}

log_warn() {
    echo "[WARN] $(date '+%Y-%m-%d %H:%M:%S') - $1"
}

log_error() {
    echo "[ERROR] $(date '+%Y-%m-%d %H:%M:%S') - $1"
}

log_success() {
    echo "[SUCCESS] $(date '+%Y-%m-%d %H:%M:%S') - $1"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        exit 1
    fi
    log_info "Root privileges confirmed"
}

backup_file() {
    local file="$1"
    if [[ -f "$file" ]]; then
        local backup="${file}.bak.${TIMESTAMP}"
        cp "$file" "$backup"
        log_info "Backed up ${file} to ${backup}"
    fi
}

# Check if a line exists in a file (for idempotency)
line_in_file() {
    local file="$1"
    local line="$2"
    grep -qF "$line" "$file" 2>/dev/null
}

# Add line to file if not already present
ensure_line_in_file() {
    local file="$1"
    local line="$2"
    if ! line_in_file "$file" "$line"; then
        echo "$line" >> "$file"
        log_info "Added line to ${file}: ${line}"
    else
        log_info "Line already exists in ${file}: ${line}"
    fi
}

# Check if OVS bridge exists
ovs_bridge_exists() {
    local bridge_name="$1"
    ovs-vsctl br-exists "$bridge_name" 2>/dev/null
}

# ============================================================================
# LOAD CONFIGURATION
# ============================================================================

load_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        log_error "Configuration file not found: $CONFIG_FILE"
        log_error "Please copy configs/cluster.env.example to configs/cluster.env and edit it."
        exit 1
    fi
    
    # shellcheck source=/dev/null
    source "$CONFIG_FILE"
    log_info "Configuration loaded from ${CONFIG_FILE}"
    
    # Export all variables for envsubst and child processes
    export HOST_CONTROLLER HOST_COMPUTE HOST_NEUTRON DOMAIN_NAME
    export IP_CONTROLLER_MGMT IP_CONTROLLER_PUBLIC
    export IP_COMPUTE_MGMT IP_COMPUTE_PUBLIC
    export IP_NEUTRON_MGMT IP_NEUTRON_PUBLIC
    export IFACE_COMPUTE_MGMT IFACE_COMPUTE_PUBLIC
    export DB_HOST
    export NOVA_DB_USER NOVA_DB_PASS
    export NEUTRON_DB_USER NEUTRON_DB_PASS
    export RABBIT_HOST RABBIT_USER RABBIT_PASS
    export MEMCACHED_HOST MEMCACHED_PORT
    export SERVICE_PASS NOVA_PASS NEUTRON_PASS PLACEMENT_PASS
    export METADATA_SECRET METADATA_HOST METADATA_PORT
    export REGION_NAME OS_PROJECT_DOMAIN_NAME OS_USER_DOMAIN_NAME
    export PHYSNET_NAME OVS_BRIDGE_INTERNAL
    export VNC_PROXY_HOST VNC_PROXY_PORT
    export TUNNEL_IP_COMPUTE
    
    # Set local variables for this node
    MY_IP="${IP_COMPUTE_MGMT}"
    LOCAL_TUNNEL_IP="${IP_COMPUTE_MGMT}"
    export MY_IP LOCAL_TUNNEL_IP
}

# ============================================================================
# STEP 1: BASE OS PREPARATION
# ============================================================================

prepare_os() {
    log_info "========== STEP 1: Base OS Preparation =========="
    
    log_info "Updating package lists..."
    apt-get update -y
    
    log_info "Installing software-properties-common..."
    apt-get install -y software-properties-common
    
    log_info "Adding OpenStack Yoga repository..."
    add-apt-repository -y cloud-archive:yoga || log_warn "Repository may already be added"
    
    log_info "Updating package lists after adding repository..."
    apt-get update -y
    
    log_info "Upgrading packages..."
    apt-get dist-upgrade -y
    
    log_info "Installing cpu-checker..."
    apt-get install -y cpu-checker
    
    log_info "Checking KVM support..."
    if kvm-ok; then
        log_success "KVM acceleration is available"
        KVM_AVAILABLE=true
    else
        log_warn "KVM acceleration is NOT available. Will use QEMU emulation."
        KVM_AVAILABLE=false
    fi
    
    log_success "Base OS preparation completed"
}

# ============================================================================
# STEP 2: CONFIGURE HOSTS FILE
# ============================================================================

configure_hosts() {
    log_info "========== STEP 2: Configure Hosts File =========="
    
    backup_file /etc/hosts
    
    # Build FQDN suffix
    local fqdn_suffix=""
    if [[ -n "${DOMAIN_NAME:-}" ]]; then
        fqdn_suffix=".${DOMAIN_NAME}"
    fi
    
    # Add entries if not present
    ensure_line_in_file /etc/hosts "${IP_CONTROLLER_PUBLIC} ${HOST_CONTROLLER}${fqdn_suffix} ${HOST_CONTROLLER}"
    ensure_line_in_file /etc/hosts "${IP_NEUTRON_PUBLIC} ${HOST_NEUTRON}${fqdn_suffix} ${HOST_NEUTRON}"
    ensure_line_in_file /etc/hosts "${IP_COMPUTE_PUBLIC} ${HOST_COMPUTE}${fqdn_suffix} ${HOST_COMPUTE}"
    
    log_info "Setting hostname to ${HOST_COMPUTE}..."
    echo "${HOST_COMPUTE}" > /etc/hostname
    hostname "${HOST_COMPUTE}"
    
    log_info "Verifying FQDN..."
    hostname --fqdn || log_warn "FQDN verification failed (non-critical)"
    
    log_success "Hosts configuration completed"
}

# ============================================================================
# STEP 3: CONFIGURE NTP AND SYSCTL
# ============================================================================

configure_ntp() {
    log_info "========== STEP 3a: Configure NTP =========="
    
    log_info "Installing NTP..."
    apt-get install -y ntp
    
    log_info "Enabling and starting NTP service..."
    systemctl enable ntp
    systemctl restart ntp
    
    log_success "NTP configured"
}

configure_sysctl() {
    log_info "========== STEP 3b: Configure Sysctl =========="
    
    backup_file /etc/sysctl.conf
    
    ensure_line_in_file /etc/sysctl.conf "net.ipv4.ip_forward=1"
    ensure_line_in_file /etc/sysctl.conf "net.ipv4.conf.all.rp_filter=0"
    ensure_line_in_file /etc/sysctl.conf "net.ipv4.conf.default.rp_filter=0"
    
    log_info "Applying sysctl settings..."
    sysctl -p
    
    log_success "Sysctl configuration completed"
}

# ============================================================================
# STEP 4: INSTALL AND CONFIGURE OPEN VSWITCH
# ============================================================================

install_openvswitch() {
    log_info "========== STEP 4: Install and Configure Open vSwitch =========="
    
    log_info "Installing Open vSwitch..."
    apt-get install -y openvswitch-switch
    
    log_info "Enabling Open vSwitch service..."
    systemctl enable openvswitch-switch
    systemctl start openvswitch-switch
    
    log_info "Waiting for OVS to start..."
    sleep 3
    
    # Create internal bridge (br-int)
    log_info "Creating internal bridge ${OVS_BRIDGE_INTERNAL}..."
    if ! ovs_bridge_exists "${OVS_BRIDGE_INTERNAL}"; then
        ovs-vsctl add-br "${OVS_BRIDGE_INTERNAL}"
        log_info "Created bridge ${OVS_BRIDGE_INTERNAL}"
    else
        log_info "Bridge ${OVS_BRIDGE_INTERNAL} already exists"
    fi
    
    log_info "Verifying OVS configuration..."
    ovs-vsctl show
    
    log_success "Open vSwitch installed and configured"
}

# ============================================================================
# STEP 5: INSTALL AND CONFIGURE KVM/LIBVIRT
# ============================================================================

install_kvm() {
    log_info "========== STEP 5: Install and Configure KVM/Libvirt =========="
    
    log_info "Installing KVM and Libvirt packages..."
    apt-get install -y \
        qemu-kvm \
        libvirt-daemon-system \
        libvirt-daemon \
        virtinst \
        qemu-system-data
    
    log_info "Configuring QEMU cgroup device ACL..."
    backup_file /etc/libvirt/qemu.conf
    
    # Add cgroup_device_acl if not present
    if ! grep -q "cgroup_device_acl" /etc/libvirt/qemu.conf; then
        cat >> /etc/libvirt/qemu.conf << 'EOF'

cgroup_device_acl = [
"/dev/null", "/dev/full", "/dev/zero",
"/dev/random", "/dev/urandom",
"/dev/ptmx", "/dev/kvm", "/dev/kqemu",
"/dev/rtc", "/dev/hpet","/dev/net/tun"
]
EOF
        log_info "Added cgroup_device_acl configuration"
    fi
    
    log_info "Removing default libvirt network..."
    virsh net-destroy default 2>/dev/null || log_info "Default network already stopped"
    virsh net-undefine default 2>/dev/null || log_info "Default network already undefined"
    
    log_info "Configuring libvirt for live migration..."
    backup_file /etc/libvirt/libvirtd.conf
    
    # Update or add settings for live migration
    if ! grep -q "^listen_tls = 0" /etc/libvirt/libvirtd.conf; then
        {
            echo ""
            echo "# OpenStack Live Migration Configuration"
            echo "listen_tls = 0"
            echo "listen_tcp = 1"
            echo 'auth_tcp = "none"'
        } >> /etc/libvirt/libvirtd.conf
    fi
    
    log_info "Restarting libvirt service..."
    systemctl restart libvirtd
    systemctl enable libvirtd
    
    log_success "KVM/Libvirt installed and configured"
}

# ============================================================================
# STEP 6: INSTALL NEUTRON AGENT
# ============================================================================

install_neutron_agent() {
    log_info "========== STEP 6: Install Neutron OVS Agent =========="
    
    log_info "Installing Neutron OVS Agent..."
    apt-get install -y neutron-openvswitch-agent
    
    log_success "Neutron OVS Agent installed"
}

configure_neutron_agent() {
    log_info "Configuring Neutron Agent..."
    
    # Configure neutron.conf
    backup_file /etc/neutron/neutron.conf
    
    cat > /etc/neutron/neutron.conf << EOF
[DEFAULT]
debug = ${DEBUG_MODE:-False}
core_plugin = ml2
service_plugins = router
allow_overlapping_ips = True
verbose = True
auth_strategy = keystone
notify_nova_on_port_status_changes = True
notify_nova_on_port_data_changes = True
transport_url = rabbit://${RABBIT_USER}:${RABBIT_PASS}@${RABBIT_HOST}
bind_host = 0.0.0.0
bind_port = 9696
interface_driver = openvswitch
lock_path = /var/lib/neutron/tmp

[keystone_authtoken]
www_authenticate_uri = http://${IP_CONTROLLER_MGMT}:5000
auth_url = http://${IP_CONTROLLER_MGMT}:5000
memcached_servers = ${MEMCACHED_HOST}:${MEMCACHED_PORT}
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
project_name = service
username = neutron
password = ${NEUTRON_PASS}
insecure = false

[agent]
root_helper = sudo /usr/bin/neutron-rootwrap /etc/neutron/rootwrap.conf

[database]
connection = mysql+pymysql://${NEUTRON_DB_USER}:${NEUTRON_DB_PASS}@${DB_HOST}/neutron

[nova]
auth_url = http://${IP_CONTROLLER_MGMT}:5000
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
region_name = ${REGION_NAME}
project_name = service
username = nova
password = ${NOVA_PASS}

[oslo_concurrency]
lock_path = /var/lib/neutron/tmp

[placement]
auth_url = http://${IP_CONTROLLER_MGMT}:5000
os_region_name = ${REGION_NAME}
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
project_name = service
username = placement
password = ${PLACEMENT_PASS}
EOF
    
    # Configure OVS Agent
    backup_file /etc/neutron/plugins/ml2/openvswitch_agent.ini
    
    cat > /etc/neutron/plugins/ml2/openvswitch_agent.ini << EOF
[agent]
tunnel_types = vxlan
l2_population = True
arp_responder = true

[ovs]
local_ip = ${LOCAL_TUNNEL_IP}

[securitygroup]
enable_security_group = true
firewall_driver = iptables_hybrid
EOF
    
    log_info "Restarting Neutron OVS Agent..."
    systemctl restart neutron-openvswitch-agent
    systemctl enable neutron-openvswitch-agent
    
    log_success "Neutron Agent configured"
}

# ============================================================================
# STEP 7: INSTALL AND CONFIGURE NOVA COMPUTE
# ============================================================================

install_nova_compute() {
    log_info "========== STEP 7: Install Nova Compute =========="
    
    log_info "Installing Nova Compute packages..."
    apt-get install -y \
        nova-compute \
        nova-compute-kvm \
        qemu-system-data
    
    log_success "Nova Compute packages installed"
}

configure_nova_compute() {
    log_info "Configuring Nova Compute..."
    
    backup_file /etc/nova/nova.conf
    
    cat > /etc/nova/nova.conf << EOF
[DEFAULT]
enabled_apis = osapi_compute,metadata
rpc_backend = rabbit
auth_strategy = keystone
my_ip = ${MY_IP}
use_neutron = True
firewall_driver = nova.virt.firewall.NoopFirewallDriver
transport_url = rabbit://${RABBIT_USER}:${RABBIT_PASS}@${RABBIT_HOST}

[api]
auth_strategy = keystone

[vnc]
enabled = true
server_listen = 0.0.0.0
server_proxyclient_address = ${MY_IP}
novncproxy_base_url = http://${VNC_PROXY_HOST}:${VNC_PROXY_PORT}/vnc_auto.html

[api_database]
connection = mysql+pymysql://${NOVA_DB_USER}:${NOVA_DB_PASS}@${DB_HOST}/nova_api

[database]
connection = mysql+pymysql://${NOVA_DB_USER}:${NOVA_DB_PASS}@${DB_HOST}/nova

[cinder]
os_region_name = ${REGION_NAME}

[keystone_authtoken]
www_authenticate_uri = http://${IP_CONTROLLER_MGMT}:5000
auth_url = http://${IP_CONTROLLER_MGMT}:5000
memcached_servers = ${MEMCACHED_HOST}:${MEMCACHED_PORT}
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
project_name = service
username = nova
password = ${NOVA_PASS}
insecure = false

[glance]
api_servers = http://${IP_CONTROLLER_MGMT}:9292

[oslo_concurrency]
lock_path = /var/lib/nova/tmp

[neutron]
service_metadata_proxy = True
metadata_proxy_shared_secret = ${METADATA_SECRET}
auth_url = http://${IP_CONTROLLER_MGMT}:5000
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
region_name = ${REGION_NAME}
project_name = service
username = neutron
password = ${NEUTRON_PASS}
insecure = false

[wsgi]
api_paste_config = /etc/nova/api-paste.ini

[placement]
os_region_name = ${REGION_NAME}
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
project_name = service
auth_type = password
user_domain_name = ${OS_USER_DOMAIN_NAME}
auth_url = http://${IP_CONTROLLER_MGMT}:5000
username = placement
password = ${PLACEMENT_PASS}
EOF
    
    log_info "Configuring nova-compute.conf for virtualization type..."
    backup_file /etc/nova/nova-compute.conf
    
    # Determine virtualization type
    if [[ "${KVM_AVAILABLE:-false}" == "true" ]]; then
        VIRT_TYPE="kvm"
    else
        VIRT_TYPE="qemu"
        log_warn "Using QEMU emulation - performance will be significantly reduced"
    fi
    
    cat > /etc/nova/nova-compute.conf << EOF
[libvirt]
virt_type = ${VIRT_TYPE}
EOF
    
    log_info "Restarting Nova Compute..."
    systemctl restart nova-compute
    systemctl enable nova-compute
    
    log_success "Nova Compute configured (virt_type: ${VIRT_TYPE})"
}

# ============================================================================
# STEP 8: VERIFICATION
# ============================================================================

verify_installation() {
    log_info "========== STEP 8: Verification =========="
    
    log_info "Checking Nova Compute status..."
    systemctl status nova-compute --no-pager -l || log_warn "Nova Compute status check failed"
    
    log_info "Checking Neutron OVS Agent status..."
    systemctl status neutron-openvswitch-agent --no-pager -l || log_warn "OVS Agent status check failed"
    
    log_info "Checking libvirt status..."
    systemctl status libvirtd --no-pager -l || log_warn "Libvirt status check failed"
    
    log_info "Checking OVS status..."
    ovs-vsctl show
    
    log_info ""
    log_info "============================================================"
    log_info "IMPORTANT: Run the following on the CONTROLLER node to"
    log_info "discover this compute host:"
    log_info ""
    log_info "  su -s /bin/sh -c \"nova-manage cell_v2 discover_hosts --verbose\" nova"
    log_info ""
    log_info "Then verify with:"
    log_info "  source /root/admin-openrc"
    log_info "  openstack compute service list"
    log_info "  openstack hypervisor list"
    log_info "  openstack network agent list"
    log_info "============================================================"
    
    log_success "Verification completed"
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

main() {
    log_info "Starting OpenStack Yoga Compute Node Installation..."
    
    KVM_AVAILABLE=false
    
    check_root
    load_config
    
    prepare_os
    configure_hosts
    configure_ntp
    configure_sysctl
    
    install_openvswitch
    install_kvm
    
    install_neutron_agent
    configure_neutron_agent
    
    install_nova_compute
    configure_nova_compute
    
    verify_installation
    
    echo ""
    echo "============================================================================"
    echo "OpenStack Yoga Compute Node Installation COMPLETED"
    echo "============================================================================"
    echo ""
    echo "Virtualization Type: ${VIRT_TYPE:-qemu}"
    echo ""
    echo "IMPORTANT - NEXT STEPS ON CONTROLLER:"
    echo ""
    echo "1. Discover this compute host:"
    echo "   su -s /bin/sh -c \"nova-manage cell_v2 discover_hosts --verbose\" nova"
    echo ""
    echo "2. Restart controller Nova services:"
    echo "   service nova-api restart"
    echo "   service nova-conductor restart"
    echo "   service nova-scheduler restart"
    echo "   service nova-novncproxy restart"
    echo ""
    echo "3. Verify the compute node is detected:"
    echo "   source /root/admin-openrc"
    echo "   openstack compute service list"
    echo "   openstack hypervisor list"
    echo ""
    echo "Log file: ${LOG_FILE}"
    echo "============================================================================"
}

# Run main function
main "$@"
