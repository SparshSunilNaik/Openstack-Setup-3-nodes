#!/bin/bash
# ============================================================================
# OpenStack Yoga - Neutron/Network Node Installation Script
# ============================================================================
# This script automates the installation and configuration of OpenStack Yoga
# networking services on the dedicated network node, based on the provided
# installation manuals.
#
# Services installed:
#   - Open vSwitch (OVS)
#   - Neutron OVS Agent
#   - Neutron L3 Agent
#   - Neutron DHCP Agent
#   - Neutron Metadata Agent
#
# Prerequisites:
#   - Ubuntu 20.04/22.04 LTS
#   - Root privileges
#   - Network connectivity to controller node
#   - cluster.env properly configured
#   - Controller node must be configured first
#
# Usage:
#   1. Edit configs/cluster.env with your values
#   2. Run: sudo ./neutron.sh
# ============================================================================

set -euo pipefail

# ============================================================================
# INITIALIZATION
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARENT_DIR="$(dirname "$SCRIPT_DIR")"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="${PARENT_DIR}/logs/neutron-${TIMESTAMP}.log"
TEMPLATE_DIR="${PARENT_DIR}/templates"
CONFIG_FILE="${PARENT_DIR}/configs/cluster.env"

# Create logs directory if it doesn't exist
mkdir -p "${PARENT_DIR}/logs"

# Redirect all output to log file while also displaying on console
exec > >(tee -a "$LOG_FILE") 2>&1

echo "============================================================================"
echo "OpenStack Yoga Neutron/Network Node Installation"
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
    export IFACE_NEUTRON_MGMT IFACE_NEUTRON_PUBLIC
    export DB_HOST
    export NEUTRON_DB_USER NEUTRON_DB_PASS
    export RABBIT_HOST RABBIT_USER RABBIT_PASS
    export MEMCACHED_HOST MEMCACHED_PORT
    export SERVICE_PASS NEUTRON_PASS NOVA_PASS PLACEMENT_PASS
    export METADATA_SECRET METADATA_HOST METADATA_PORT
    export REGION_NAME OS_PROJECT_DOMAIN_NAME OS_USER_DOMAIN_NAME
    export ML2_TYPE_DRIVERS ML2_TENANT_NETWORK_TYPES ML2_MECHANISM_DRIVERS ML2_EXTENSION_DRIVERS
    export VXLAN_VNI_RANGE_START VXLAN_VNI_RANGE_END
    export PHYSNET_NAME OVS_BRIDGE_EXTERNAL OVS_BRIDGE_INTERNAL
    export TUNNEL_IP_NEUTRON
    
    # Set local variables for this node
    LOCAL_TUNNEL_IP="${IP_NEUTRON_MGMT}"
    export LOCAL_TUNNEL_IP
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
    
    log_info "Checking KVM support (optional for network node)..."
    kvm-ok || log_warn "KVM acceleration not available (OK for network node)"
    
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
    
    log_info "Setting hostname to ${HOST_NEUTRON}..."
    echo "${HOST_NEUTRON}" > /etc/hostname
    hostname "${HOST_NEUTRON}"
    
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
    
    log_success "Open vSwitch installed"
}

configure_ovs_bridges() {
    log_info "Configuring OVS bridges..."
    
    # Create external bridge (br-ex)
    log_info "Creating external bridge ${OVS_BRIDGE_EXTERNAL}..."
    if ! ovs_bridge_exists "${OVS_BRIDGE_EXTERNAL}"; then
        ovs-vsctl add-br "${OVS_BRIDGE_EXTERNAL}"
        log_info "Created bridge ${OVS_BRIDGE_EXTERNAL}"
    else
        log_info "Bridge ${OVS_BRIDGE_EXTERNAL} already exists"
    fi
    
    # Create internal bridge (br-int)
    log_info "Creating internal bridge ${OVS_BRIDGE_INTERNAL}..."
    if ! ovs_bridge_exists "${OVS_BRIDGE_INTERNAL}"; then
        ovs-vsctl add-br "${OVS_BRIDGE_INTERNAL}"
        log_info "Created bridge ${OVS_BRIDGE_INTERNAL}"
    else
        log_info "Bridge ${OVS_BRIDGE_INTERNAL} already exists"
    fi
    
    # Add public interface to br-ex
    # WARNING: This may cause network disruption if not properly configured
    log_warn "Adding ${IFACE_NEUTRON_PUBLIC} to ${OVS_BRIDGE_EXTERNAL}..."
    log_warn "This may require network reconfiguration!"
    
    # Check if port already exists
    if ! ovs-vsctl list-ports "${OVS_BRIDGE_EXTERNAL}" | grep -q "^${IFACE_NEUTRON_PUBLIC}$"; then
        ovs-vsctl add-port "${OVS_BRIDGE_EXTERNAL}" "${IFACE_NEUTRON_PUBLIC}"
        log_info "Added port ${IFACE_NEUTRON_PUBLIC} to ${OVS_BRIDGE_EXTERNAL}"
    else
        log_info "Port ${IFACE_NEUTRON_PUBLIC} already in ${OVS_BRIDGE_EXTERNAL}"
    fi
    
    log_info "Verifying OVS configuration..."
    ovs-vsctl show
    
    log_success "OVS bridges configured"
}

# ============================================================================
# STEP 5: INSTALL NEUTRON COMPONENTS
# ============================================================================

install_neutron() {
    log_info "========== STEP 5: Install Neutron Components =========="
    
    log_info "Installing Neutron packages..."
    apt-get install -y \
        neutron-openvswitch-agent \
        neutron-l3-agent \
        neutron-dhcp-agent \
        neutron-metadata-agent \
        python3-neutronclient
    
    log_success "Neutron packages installed"
}

# ============================================================================
# STEP 6: CONFIGURE NEUTRON
# ============================================================================

configure_neutron() {
    log_info "========== STEP 6: Configure Neutron =========="
    
    # Configure neutron.conf
    log_info "Configuring /etc/neutron/neutron.conf..."
    backup_file /etc/neutron/neutron.conf
    
    cat > /etc/neutron/neutron.conf << EOF
[DEFAULT]
debug = ${DEBUG_MODE:-False}
core_plugin = ml2
service_plugins = router
auth_strategy = keystone
state_path = /var/lib/neutron
allow_overlapping_ips = True
transport_url = rabbit://${RABBIT_USER}:${RABBIT_PASS}@${RABBIT_HOST}
interface_driver = openvswitch
bind_host = 0.0.0.0
bind_port = 9696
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
    
    log_success "/etc/neutron/neutron.conf configured"
}

configure_ovs_agent() {
    log_info "Configuring OVS Agent..."
    backup_file /etc/neutron/plugins/ml2/openvswitch_agent.ini
    
    cat > /etc/neutron/plugins/ml2/openvswitch_agent.ini << EOF
[agent]
tunnel_types = vxlan
l2_population = True
arp_responder = true

[ovs]
local_ip = ${LOCAL_TUNNEL_IP}
bridge_mappings = ${PHYSNET_NAME}:${OVS_BRIDGE_EXTERNAL}
datapath_type = system

[securitygroup]
enable_security_group = true
firewall_driver = neutron.agent.linux.iptables_firewall.OVSHybridIptablesFirewallDriver
EOF
    
    log_success "OVS Agent configured"
}

configure_l3_agent() {
    log_info "Configuring L3 Agent..."
    backup_file /etc/neutron/l3_agent.ini
    
    cat > /etc/neutron/l3_agent.ini << EOF
[DEFAULT]
interface_driver = openvswitch
external_network_bridge = ${OVS_BRIDGE_EXTERNAL}
router_delete_namespaces = True
verbose = True
EOF
    
    log_success "L3 Agent configured"
}

configure_dhcp_agent() {
    log_info "Configuring DHCP Agent..."
    backup_file /etc/neutron/dhcp_agent.ini
    
    cat > /etc/neutron/dhcp_agent.ini << EOF
[DEFAULT]
enable_isolated_metadata = True
interface_driver = openvswitch
dhcp_driver = neutron.agent.linux.dhcp.Dnsmasq
dnsmasq_config_file = /etc/neutron/dnsmasq-neutron.conf
force_metadata = true
dnsmasq_dns_servers = 1.1.1.1,8.8.8.8,8.8.4.4
EOF
    
    # Create dnsmasq config
    log_info "Creating dnsmasq configuration..."
    cat > /etc/neutron/dnsmasq-neutron.conf << EOF
dhcp-option-force=26,1400
EOF
    
    log_success "DHCP Agent configured"
}

configure_metadata_agent() {
    log_info "Configuring Metadata Agent..."
    backup_file /etc/neutron/metadata_agent.ini
    
    cat > /etc/neutron/metadata_agent.ini << EOF
[DEFAULT]
nova_metadata_host = ${METADATA_HOST}
nova_metadata_port = ${METADATA_PORT}
nova_metadata_protocol = http
metadata_proxy_shared_secret = ${METADATA_SECRET}
memcache_servers = ${MEMCACHED_HOST}:${MEMCACHED_PORT}
EOF
    
    log_success "Metadata Agent configured"
}

# ============================================================================
# STEP 7: RESTART SERVICES
# ============================================================================

restart_services() {
    log_info "========== STEP 7: Restart Services =========="
    
    log_info "Restarting Neutron OVS Agent..."
    systemctl restart neutron-openvswitch-agent
    systemctl enable neutron-openvswitch-agent
    
    log_info "Restarting Neutron L3 Agent..."
    systemctl restart neutron-l3-agent
    systemctl enable neutron-l3-agent
    
    log_info "Restarting Neutron DHCP Agent..."
    systemctl restart neutron-dhcp-agent
    systemctl enable neutron-dhcp-agent
    
    log_info "Restarting Neutron Metadata Agent..."
    systemctl restart neutron-metadata-agent
    systemctl enable neutron-metadata-agent
    
    log_success "All Neutron services restarted"
}

# ============================================================================
# STEP 8: VERIFICATION
# ============================================================================

verify_installation() {
    log_info "========== STEP 8: Verification =========="
    
    log_info "Checking Neutron OVS Agent status..."
    systemctl status neutron-openvswitch-agent --no-pager -l || log_warn "OVS Agent status check failed"
    
    log_info "Checking Neutron L3 Agent status..."
    systemctl status neutron-l3-agent --no-pager -l || log_warn "L3 Agent status check failed"
    
    log_info "Checking Neutron DHCP Agent status..."
    systemctl status neutron-dhcp-agent --no-pager -l || log_warn "DHCP Agent status check failed"
    
    log_info "Checking Neutron Metadata Agent status..."
    systemctl status neutron-metadata-agent --no-pager -l || log_warn "Metadata Agent status check failed"
    
    log_info "Checking OVS status..."
    ovs-vsctl show
    
    log_info ""
    log_info "============================================================"
    log_info "To verify Neutron agents from the CONTROLLER node, run:"
    log_info "  source /root/admin-openrc"
    log_info "  openstack network agent list"
    log_info "  or: neutron agent-list"
    log_info "============================================================"
    
    log_success "Verification completed"
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

main() {
    log_info "Starting OpenStack Yoga Neutron/Network Node Installation..."
    
    check_root
    load_config
    
    prepare_os
    configure_hosts
    configure_ntp
    configure_sysctl
    
    install_openvswitch
    configure_ovs_bridges
    
    install_neutron
    configure_neutron
    configure_ovs_agent
    configure_l3_agent
    configure_dhcp_agent
    configure_metadata_agent
    
    restart_services
    verify_installation
    
    echo ""
    echo "============================================================================"
    echo "OpenStack Yoga Neutron/Network Node Installation COMPLETED"
    echo "============================================================================"
    echo ""
    echo "IMPORTANT NOTES:"
    echo ""
    echo "1. The public interface (${IFACE_NEUTRON_PUBLIC}) has been added to ${OVS_BRIDGE_EXTERNAL}."
    echo "   You may need to update your network configuration to assign the IP to ${OVS_BRIDGE_EXTERNAL}."
    echo ""
    echo "2. Verify Neutron agents from the controller node:"
    echo "   ssh ${HOST_CONTROLLER}"
    echo "   source /root/admin-openrc"
    echo "   openstack network agent list"
    echo ""
    echo "NEXT STEPS:"
    echo "1. Run compute.sh on compute node(s)"
    echo "2. After compute node is ready, run on controller:"
    echo "   su -s /bin/sh -c \"nova-manage cell_v2 discover_hosts --verbose\" nova"
    echo ""
    echo "Log file: ${LOG_FILE}"
    echo "============================================================================"
}

# Run main function
main "$@"
