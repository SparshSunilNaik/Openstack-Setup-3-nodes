#!/bin/bash
# ============================================================================
# OpenStack Yoga - Controller Node Installation Script
# ============================================================================
# This script automates the installation and configuration of OpenStack Yoga
# services on the controller node, based on the provided installation manuals.
#
# Services installed:
#   - MariaDB (MySQL)
#   - RabbitMQ
#   - Memcached
#   - Keystone (Identity)
#   - Glance (Image)
#   - Nova (Compute - Controller components)
#   - Neutron (Networking - Server component)
#   - Placement
#   - Horizon (Dashboard)
#
# Prerequisites:
#   - Ubuntu 20.04/22.04 LTS
#   - Root privileges
#   - Network connectivity
#   - cluster.env properly configured
#
# Usage:
#   1. Edit configs/cluster.env with your values
#   2. Run: sudo ./controller.sh
# ============================================================================

set -euo pipefail

# ============================================================================
# INITIALIZATION
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARENT_DIR="$(dirname "$SCRIPT_DIR")"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="${PARENT_DIR}/logs/controller-${TIMESTAMP}.log"
TEMPLATE_DIR="${PARENT_DIR}/templates"
CONFIG_FILE="${PARENT_DIR}/configs/cluster.env"

# Create logs directory if it doesn't exist
mkdir -p "${PARENT_DIR}/logs"

# Redirect all output to log file while also displaying on console
exec > >(tee -a "$LOG_FILE") 2>&1

echo "============================================================================"
echo "OpenStack Yoga Controller Node Installation"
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

# Function to expand variables in template and write to target
apply_template() {
    local template="$1"
    local target="$2"
    
    if [[ ! -f "$template" ]]; then
        log_error "Template not found: $template"
        return 1
    fi
    
    backup_file "$target"
    envsubst < "$template" > "$target"
    log_info "Applied template ${template} to ${target}"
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

# Run MySQL command
mysql_cmd() {
    mysql -u root "$@"
}

# Check if database exists
database_exists() {
    local db_name="$1"
    mysql_cmd -e "SHOW DATABASES LIKE '${db_name}';" | grep -q "$db_name"
}

# Check if OpenStack user exists
openstack_user_exists() {
    local username="$1"
    openstack user show "$username" &>/dev/null
}

# Check if OpenStack service exists
openstack_service_exists() {
    local service_name="$1"
    openstack service show "$service_name" &>/dev/null
}

# Check if OpenStack endpoint exists
openstack_endpoint_exists() {
    local service="$1"
    local interface="$2"
    openstack endpoint list --service "$service" --interface "$interface" | grep -q "$service"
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
    
    # Export all variables for envsubst
    export HOST_CONTROLLER HOST_COMPUTE HOST_NEUTRON DOMAIN_NAME
    export IP_CONTROLLER_MGMT IP_CONTROLLER_PUBLIC
    export IP_COMPUTE_MGMT IP_COMPUTE_PUBLIC
    export IP_NEUTRON_MGMT IP_NEUTRON_PUBLIC
    export DB_HOST DB_ROOT_PASS
    export KEYSTONE_DB_USER KEYSTONE_DB_PASS
    export GLANCE_DB_USER GLANCE_DB_PASS
    export NOVA_DB_USER NOVA_DB_PASS
    export NEUTRON_DB_USER NEUTRON_DB_PASS
    export PLACEMENT_DB_USER PLACEMENT_DB_PASS
    export RABBIT_HOST RABBIT_USER RABBIT_PASS
    export MEMCACHED_HOST MEMCACHED_PORT
    export KEYSTONE_ADMIN_PASS SERVICE_PASS
    export GLANCE_PASS NOVA_PASS NEUTRON_PASS PLACEMENT_PASS
    export METADATA_SECRET METADATA_HOST METADATA_PORT
    export REGION_NAME OS_PROJECT_DOMAIN_NAME OS_USER_DOMAIN_NAME
    export OS_AUTH_URL_INTERNAL OS_AUTH_URL_PUBLIC
    export VNC_PROXY_HOST VNC_PROXY_PORT
    export ML2_TYPE_DRIVERS ML2_TENANT_NETWORK_TYPES ML2_MECHANISM_DRIVERS ML2_EXTENSION_DRIVERS
    export VXLAN_VNI_RANGE_START VXLAN_VNI_RANGE_END
    export GRE_TUNNEL_ID_START GRE_TUNNEL_ID_END
    export PHYSNET_NAME OVS_BRIDGE_EXTERNAL OVS_BRIDGE_INTERNAL
    export TIMEZONE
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
    
    log_info "Installing cpu-checker..."
    apt-get install -y cpu-checker
    
    log_info "Checking KVM support..."
    kvm-ok || log_warn "KVM acceleration may not be available (OK for controller)"
    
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
    
    log_info "Setting hostname to ${HOST_CONTROLLER}..."
    echo "${HOST_CONTROLLER}" > /etc/hostname
    hostname "${HOST_CONTROLLER}"
    
    log_info "Verifying FQDN..."
    hostname --fqdn || log_warn "FQDN verification failed (non-critical)"
    
    log_success "Hosts configuration completed"
}

# ============================================================================
# STEP 3: INSTALL PREREQUISITES (MariaDB, RabbitMQ, Memcached)
# ============================================================================

install_prerequisites() {
    log_info "========== STEP 3: Install Prerequisites =========="
    
    # Install packages
    log_info "Installing MariaDB, RabbitMQ, and Memcached..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        mariadb-server \
        python3-pymysql \
        rabbitmq-server \
        memcached \
        python3-memcache
    
    log_success "Prerequisites packages installed"
}

configure_mariadb() {
    log_info "Configuring MariaDB..."
    
    local mariadb_conf="/etc/mysql/mariadb.conf.d/99-openstack.cnf"
    backup_file "$mariadb_conf"
    
    cat > "$mariadb_conf" << 'EOF'
[mysqld]
bind-address = 0.0.0.0
default-storage-engine = innodb
innodb_file_per_table = on
max_connections = 4096
collation-server = utf8_general_ci
character-set-server = utf8
EOF
    
    log_info "Restarting MariaDB..."
    systemctl restart mariadb
    systemctl enable mariadb
    
    log_info "Securing MariaDB installation..."
    # Run mysql_secure_installation equivalent
    mysql_cmd << EOF || log_warn "Some mysql_secure commands may have failed (ok if already done)"
DELETE FROM mysql.user WHERE User='';
DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost', '127.0.0.1', '::1');
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';
FLUSH PRIVILEGES;
EOF
    
    log_success "MariaDB configured"
}

configure_rabbitmq() {
    log_info "Configuring RabbitMQ..."
    
    # Check if user already exists
    if rabbitmqctl list_users | grep -q "^${RABBIT_USER}"; then
        log_info "RabbitMQ user ${RABBIT_USER} already exists"
    else
        log_info "Adding RabbitMQ user ${RABBIT_USER}..."
        rabbitmqctl add_user "${RABBIT_USER}" "${RABBIT_PASS}"
    fi
    
    log_info "Setting RabbitMQ permissions..."
    rabbitmqctl set_permissions "${RABBIT_USER}" ".*" ".*" ".*"
    
    systemctl enable rabbitmq-server
    
    log_success "RabbitMQ configured"
}

configure_memcached() {
    log_info "Configuring Memcached..."
    
    backup_file /etc/memcached.conf
    
    # Update listen address
    sed -i 's/^-l 127.0.0.1/-l 0.0.0.0/' /etc/memcached.conf || \
        sed -i 's/^-l.*/-l 0.0.0.0/' /etc/memcached.conf
    
    log_info "Restarting Memcached..."
    systemctl restart memcached
    systemctl enable memcached
    
    log_success "Memcached configured"
}

configure_sysctl() {
    log_info "Configuring kernel networking parameters..."
    
    backup_file /etc/sysctl.conf
    
    ensure_line_in_file /etc/sysctl.conf "net.ipv4.ip_forward=1"
    ensure_line_in_file /etc/sysctl.conf "net.ipv4.conf.all.rp_filter=0"
    ensure_line_in_file /etc/sysctl.conf "net.ipv4.conf.default.rp_filter=0"
    
    log_info "Applying sysctl settings..."
    sysctl -p
    
    log_success "Sysctl configuration completed"
}

# ============================================================================
# STEP 4: INSTALL AND CONFIGURE KEYSTONE
# ============================================================================

install_keystone() {
    log_info "========== STEP 4: Install and Configure Keystone =========="
    
    log_info "Installing Keystone packages..."
    apt-get install -y keystone apache2 libapache2-mod-wsgi-py3 python3-oauth2client
    
    log_info "Creating Keystone database..."
    if ! database_exists "keystone"; then
        mysql_cmd << EOF
CREATE DATABASE keystone;
GRANT ALL ON keystone.* TO '${KEYSTONE_DB_USER}'@'localhost' IDENTIFIED BY '${KEYSTONE_DB_PASS}';
GRANT ALL ON keystone.* TO '${KEYSTONE_DB_USER}'@'%' IDENTIFIED BY '${KEYSTONE_DB_PASS}';
FLUSH PRIVILEGES;
EOF
        log_info "Keystone database created"
    else
        log_info "Keystone database already exists"
    fi
    
    log_info "Configuring Keystone..."
    backup_file /etc/keystone/keystone.conf
    
    # Apply configuration using crudini or direct config
    cat > /etc/keystone/keystone.conf << EOF
[DEFAULT]

[cache]
memcache_servers = ${MEMCACHED_HOST}:${MEMCACHED_PORT}

[database]
connection = mysql+pymysql://${KEYSTONE_DB_USER}:${KEYSTONE_DB_PASS}@${DB_HOST}/keystone

[token]
provider = fernet
EOF
    
    log_info "Synchronizing Keystone database..."
    su -s /bin/sh -c "keystone-manage db_sync" keystone
    
    log_info "Initializing Fernet keys..."
    keystone-manage fernet_setup --keystone-user keystone --keystone-group keystone
    keystone-manage credential_setup --keystone-user keystone --keystone-group keystone
    
    log_info "Bootstrapping Keystone..."
    keystone-manage bootstrap --bootstrap-password "${KEYSTONE_ADMIN_PASS}" \
        --bootstrap-admin-url "http://${IP_CONTROLLER_MGMT}:5000/v3/" \
        --bootstrap-internal-url "http://${IP_CONTROLLER_MGMT}:5000/v3/" \
        --bootstrap-public-url "http://${IP_CONTROLLER_PUBLIC}:5000/v3/" \
        --bootstrap-region-id "${REGION_NAME}"
    
    log_info "Configuring Apache for Keystone..."
    backup_file /etc/apache2/apache2.conf
    if ! grep -q "^ServerName" /etc/apache2/apache2.conf; then
        echo "ServerName ${HOST_CONTROLLER}" >> /etc/apache2/apache2.conf
    fi
    
    log_info "Restarting Apache..."
    systemctl restart apache2
    systemctl enable apache2
    
    log_success "Keystone installed and configured"
}

configure_keystone_users() {
    log_info "Configuring Keystone users and projects..."
    
    # Create admin credentials file
    log_info "Creating admin credentials file..."
    cat > /root/admin-openrc << EOF
export OS_PROJECT_DOMAIN_NAME=${OS_PROJECT_DOMAIN_NAME}
export OS_USER_DOMAIN_NAME=${OS_USER_DOMAIN_NAME}
export OS_PROJECT_NAME=admin
export OS_USERNAME=admin
export OS_PASSWORD=${KEYSTONE_ADMIN_PASS}
export OS_AUTH_URL=http://${IP_CONTROLLER_PUBLIC}:5000/v3
export OS_IDENTITY_API_VERSION=3
EOF
    chmod 600 /root/admin-openrc
    
    # Source credentials
    source /root/admin-openrc
    
    # Create _member_ role if not exists
    if ! openstack role show _member_ &>/dev/null; then
        log_info "Creating _member_ role..."
        openstack role create _member_
    fi
    
    # Add admin role to admin project and user
    log_info "Adding admin role to admin project/user..."
    openstack role add --project admin --user admin admin 2>/dev/null || log_info "Role already assigned"
    
    # Create service project if not exists
    if ! openstack project show service &>/dev/null; then
        log_info "Creating service project..."
        openstack project create --domain default --description "Service Project" service
    fi
    
    # Create demo project if not exists
    if ! openstack project show demo &>/dev/null; then
        log_info "Creating demo project..."
        openstack project create --domain default --description "Demo Project" demo
    fi
    
    # Create demo user if not exists
    if ! openstack_user_exists demo; then
        log_info "Creating demo user..."
        openstack user create --domain default --password "${KEYSTONE_DEMO_PASS}" demo
    fi
    
    # Create user role if not exists
    if ! openstack role show user &>/dev/null; then
        log_info "Creating user role..."
        openstack role create user
    fi
    
    # Add user role to demo user
    openstack role add --project demo --user demo user 2>/dev/null || log_info "Role already assigned"
    
    log_info "Verifying Keystone users..."
    openstack user list
    
    log_success "Keystone users configured"
}

# ============================================================================
# STEP 5: INSTALL AND CONFIGURE GLANCE
# ============================================================================

install_glance() {
    log_info "========== STEP 5: Install and Configure Glance =========="
    
    source /root/admin-openrc
    
    # Create Glance user
    if ! openstack_user_exists glance; then
        log_info "Creating Glance user..."
        openstack user create --domain default --password "${GLANCE_PASS}" glance
    fi
    
    # Add admin role to glance user
    openstack role add --project service --user glance admin 2>/dev/null || log_info "Role already assigned"
    
    # Create Glance service
    if ! openstack_service_exists glance; then
        log_info "Creating Glance service..."
        openstack service create --name glance --description "OpenStack Image service" image
    fi
    
    # Create endpoints
    if ! openstack_endpoint_exists glance public; then
        log_info "Creating Glance endpoints..."
        openstack endpoint create --region "${REGION_NAME}" image public "http://${IP_CONTROLLER_PUBLIC}:9292"
        openstack endpoint create --region "${REGION_NAME}" image internal "http://${IP_CONTROLLER_MGMT}:9292"
        openstack endpoint create --region "${REGION_NAME}" image admin "http://${IP_CONTROLLER_MGMT}:9292"
    fi
    
    log_info "Installing Glance packages..."
    apt-get install -y glance
    
    log_info "Creating Glance database..."
    if ! database_exists "glance"; then
        mysql_cmd << EOF
CREATE DATABASE glance;
GRANT ALL ON glance.* TO '${GLANCE_DB_USER}'@'localhost' IDENTIFIED BY '${GLANCE_DB_PASS}';
GRANT ALL ON glance.* TO '${GLANCE_DB_USER}'@'%' IDENTIFIED BY '${GLANCE_DB_PASS}';
FLUSH PRIVILEGES;
EOF
    fi
    
    log_info "Configuring Glance..."
    backup_file /etc/glance/glance-api.conf
    
    cat > /etc/glance/glance-api.conf << EOF
[DEFAULT]
bind_host = 0.0.0.0
transport_url = rabbit://${RABBIT_USER}:${RABBIT_PASS}@${RABBIT_HOST}

[database]
connection = mysql+pymysql://${GLANCE_DB_USER}:${GLANCE_DB_PASS}@${DB_HOST}/glance

[glance_store]
stores = file,http
default_store = file
filesystem_store_datadir = /var/lib/glance/images/

[paste_deploy]
flavor = keystone

[keystone_authtoken]
www_authenticate_uri = http://${IP_CONTROLLER_MGMT}:5000
auth_url = http://${IP_CONTROLLER_MGMT}:5000
memcached_servers = ${MEMCACHED_HOST}:${MEMCACHED_PORT}
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
project_name = service
username = glance
password = ${GLANCE_PASS}
EOF
    
    log_info "Synchronizing Glance database..."
    su -s /bin/sh -c "glance-manage db_sync" glance
    
    log_info "Restarting Glance service..."
    systemctl restart glance-api
    systemctl enable glance-api
    
    log_success "Glance installed and configured"
}

verify_glance() {
    log_info "Verifying Glance installation..."
    
    source /root/admin-openrc
    
    # Download and upload test image
    if ! openstack image show cirros &>/dev/null; then
        log_info "Downloading Cirros test image..."
        if [[ ! -f /tmp/cirros-0.4.0-x86_64-disk.img ]]; then
            wget -q http://download.cirros-cloud.net/0.4.0/cirros-0.4.0-x86_64-disk.img -O /tmp/cirros-0.4.0-x86_64-disk.img || \
                log_warn "Could not download Cirros image (network may be unavailable)"
        fi
        
        if [[ -f /tmp/cirros-0.4.0-x86_64-disk.img ]]; then
            log_info "Uploading Cirros image to Glance..."
            glance image-create --name "cirros" \
                --file /tmp/cirros-0.4.0-x86_64-disk.img \
                --disk-format qcow2 --container-format bare \
                --visibility=public
        fi
    fi
    
    log_info "Listing images..."
    openstack image list
    
    log_success "Glance verification completed"
}

# ============================================================================
# STEP 6: INSTALL AND CONFIGURE NEUTRON (Controller Components)
# ============================================================================

install_neutron_controller() {
    log_info "========== STEP 6: Install Neutron (Controller) =========="
    
    source /root/admin-openrc
    
    # Create Neutron user
    if ! openstack_user_exists neutron; then
        log_info "Creating Neutron user..."
        openstack user create --domain default --password "${NEUTRON_PASS}" neutron
    fi
    
    openstack role add --project service --user neutron admin 2>/dev/null || log_info "Role already assigned"
    
    # Create Neutron service
    if ! openstack_service_exists neutron; then
        log_info "Creating Neutron service..."
        openstack service create --name neutron --description "OpenStack Networking" network
    fi
    
    # Create endpoints
    if ! openstack_endpoint_exists neutron public; then
        log_info "Creating Neutron endpoints..."
        openstack endpoint create --region "${REGION_NAME}" network public "http://${IP_CONTROLLER_PUBLIC}:9696"
        openstack endpoint create --region "${REGION_NAME}" network internal "http://${IP_CONTROLLER_MGMT}:9696"
        openstack endpoint create --region "${REGION_NAME}" network admin "http://${IP_CONTROLLER_MGMT}:9696"
    fi
    
    log_info "Installing Neutron server packages..."
    apt-get install -y neutron-server python3-neutronclient
    
    log_info "Creating Neutron database..."
    if ! database_exists "neutron"; then
        mysql_cmd << EOF
CREATE DATABASE neutron;
GRANT ALL ON neutron.* TO '${NEUTRON_DB_USER}'@'localhost' IDENTIFIED BY '${NEUTRON_DB_PASS}';
GRANT ALL ON neutron.* TO '${NEUTRON_DB_USER}'@'%' IDENTIFIED BY '${NEUTRON_DB_PASS}';
FLUSH PRIVILEGES;
EOF
    fi
    
    log_info "Configuring Neutron ML2 plugin..."
    backup_file /etc/neutron/plugins/ml2/ml2_conf.ini
    
    cat > /etc/neutron/plugins/ml2/ml2_conf.ini << EOF
[ml2]
type_drivers = ${ML2_TYPE_DRIVERS}
tenant_network_types = ${ML2_TENANT_NETWORK_TYPES}
mechanism_drivers = ${ML2_MECHANISM_DRIVERS}
extension_drivers = ${ML2_EXTENSION_DRIVERS}

[ml2_type_flat]
flat_networks = ${PHYSNET_NAME}

[ml2_type_vxlan]
vni_ranges = ${VXLAN_VNI_RANGE_START}:${VXLAN_VNI_RANGE_END}

[ml2_type_gre]
tunnel_id_ranges = ${GRE_TUNNEL_ID_START}:${GRE_TUNNEL_ID_END}

[securitygroup]
enable_ipset = true
enable_security_group = True
firewall_driver = neutron.agent.linux.iptables_firewall.IptablesFirewallDriver
EOF
    
    log_info "Configuring Neutron server..."
    backup_file /etc/neutron/neutron.conf
    
    cat > /etc/neutron/neutron.conf << EOF
[DEFAULT]
debug = ${DEBUG_MODE:-False}
bind_host = 0.0.0.0
bind_port = 9696
core_plugin = ml2
service_plugins = router
auth_strategy = keystone
state_path = /var/lib/neutron
dhcp_agent_notification = True
allow_overlapping_ips = True
notify_nova_on_port_status_changes = True
notify_nova_on_port_data_changes = True
transport_url = rabbit://${RABBIT_USER}:${RABBIT_PASS}@${RABBIT_HOST}
interface_driver = openvswitch
lock_path = /var/lib/neutron/tmp

[agent]
root_helper = sudo /usr/bin/neutron-rootwrap /etc/neutron/rootwrap.conf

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
insecure = false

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
    
    log_info "Synchronizing Neutron database..."
    su -s /bin/sh -c "neutron-db-manage --config-file /etc/neutron/neutron.conf \
        --config-file /etc/neutron/plugins/ml2/ml2_conf.ini upgrade head" neutron
    
    log_info "Restarting Neutron server..."
    systemctl restart neutron-server
    systemctl enable neutron-server
    
    log_success "Neutron controller components installed"
}

# ============================================================================
# STEP 7: INSTALL AND CONFIGURE NOVA (Controller Components)
# ============================================================================

install_nova_controller() {
    log_info "========== STEP 7: Install Nova (Controller) =========="
    
    source /root/admin-openrc
    
    # Create Nova user
    if ! openstack_user_exists nova; then
        log_info "Creating Nova user..."
        openstack user create --domain default --password "${NOVA_PASS}" nova
    fi
    
    openstack role add --project service --user nova admin 2>/dev/null || log_info "Role already assigned"
    
    # Create Nova service
    if ! openstack_service_exists nova; then
        log_info "Creating Nova service..."
        openstack service create --name nova --description "OpenStack Compute" compute
    fi
    
    # Create Nova endpoints
    if ! openstack_endpoint_exists nova public; then
        log_info "Creating Nova endpoints..."
        openstack endpoint create --region "${REGION_NAME}" compute public "http://${IP_CONTROLLER_PUBLIC}:8774/v2.1/%\(tenant_id\)s"
        openstack endpoint create --region "${REGION_NAME}" compute internal "http://${IP_CONTROLLER_MGMT}:8774/v2.1/%\(tenant_id\)s"
        openstack endpoint create --region "${REGION_NAME}" compute admin "http://${IP_CONTROLLER_MGMT}:8774/v2.1/%\(tenant_id\)s"
    fi
    
    # Create Placement user
    if ! openstack_user_exists placement; then
        log_info "Creating Placement user..."
        openstack user create --domain default --password "${PLACEMENT_PASS}" placement
    fi
    
    openstack role add --project service --user placement admin 2>/dev/null || log_info "Role already assigned"
    
    # Create Placement service
    if ! openstack_service_exists placement; then
        log_info "Creating Placement service..."
        openstack service create --name placement --description "Placement API" placement
    fi
    
    # Create Placement endpoints
    if ! openstack_endpoint_exists placement public; then
        log_info "Creating Placement endpoints..."
        openstack endpoint create --region "${REGION_NAME}" placement public "http://${IP_CONTROLLER_PUBLIC}:8778"
        openstack endpoint create --region "${REGION_NAME}" placement internal "http://${IP_CONTROLLER_MGMT}:8778"
        openstack endpoint create --region "${REGION_NAME}" placement admin "http://${IP_CONTROLLER_MGMT}:8778"
    fi
    
    log_info "Installing Nova packages..."
    apt-get install -y nova-api nova-conductor nova-scheduler nova-novncproxy placement-api python3-novaclient
    
    log_info "Creating Nova databases..."
    if ! database_exists "nova"; then
        mysql_cmd << EOF
CREATE DATABASE nova;
GRANT ALL ON nova.* TO '${NOVA_DB_USER}'@'localhost' IDENTIFIED BY '${NOVA_DB_PASS}';
GRANT ALL ON nova.* TO '${NOVA_DB_USER}'@'%' IDENTIFIED BY '${NOVA_DB_PASS}';
CREATE DATABASE nova_api;
GRANT ALL ON nova_api.* TO '${NOVA_DB_USER}'@'localhost' IDENTIFIED BY '${NOVA_DB_PASS}';
GRANT ALL ON nova_api.* TO '${NOVA_DB_USER}'@'%' IDENTIFIED BY '${NOVA_DB_PASS}';
CREATE DATABASE nova_cell0;
GRANT ALL ON nova_cell0.* TO '${NOVA_DB_USER}'@'localhost' IDENTIFIED BY '${NOVA_DB_PASS}';
GRANT ALL ON nova_cell0.* TO '${NOVA_DB_USER}'@'%' IDENTIFIED BY '${NOVA_DB_PASS}';
CREATE DATABASE placement;
GRANT ALL ON placement.* TO '${PLACEMENT_DB_USER}'@'localhost' IDENTIFIED BY '${PLACEMENT_DB_PASS}';
GRANT ALL ON placement.* TO '${PLACEMENT_DB_USER}'@'%' IDENTIFIED BY '${PLACEMENT_DB_PASS}';
FLUSH PRIVILEGES;
EOF
    fi
    
    log_info "Configuring Nova..."
    backup_file /etc/nova/nova.conf
    
    cat > /etc/nova/nova.conf << EOF
[DEFAULT]
osapi_compute_listen = ${IP_CONTROLLER_PUBLIC}
osapi_compute_listen_port = 8774
metadata_listen = ${IP_CONTROLLER_MGMT}
metadata_listen_port = 8775
enabled_apis = osapi_compute,metadata
my_ip = ${IP_CONTROLLER_MGMT}
use_neutron = True
firewall_driver = nova.virt.firewall.NoopFirewallDriver
transport_url = rabbit://${RABBIT_USER}:${RABBIT_PASS}@${RABBIT_HOST}

[api]
auth_strategy = keystone

[vnc]
enabled = true
server_listen = 0.0.0.0
server_proxyclient_address = ${IP_CONTROLLER_MGMT}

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

[glance]
api_servers = http://${IP_CONTROLLER_MGMT}:9292

[oslo_concurrency]
lock_path = /var/lib/nova/tmp

[neutron]
auth_url = http://${IP_CONTROLLER_MGMT}:5000
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
region_name = ${REGION_NAME}
project_name = service
username = neutron
password = ${NEUTRON_PASS}
service_metadata_proxy = true
metadata_proxy_shared_secret = ${METADATA_SECRET}
insecure = false

[placement]
auth_url = http://${IP_CONTROLLER_MGMT}:5000
os_region_name = ${REGION_NAME}
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
project_name = service
username = placement
password = ${PLACEMENT_PASS}

[wsgi]
api_paste_config = /etc/nova/api-paste.ini
EOF
    
    log_info "Configuring Placement..."
    backup_file /etc/placement/placement.conf
    
    cat > /etc/placement/placement.conf << EOF
[DEFAULT]
debug = false

[api]
auth_strategy = keystone

[keystone_authtoken]
www_authenticate_uri = http://${IP_CONTROLLER_MGMT}:5000
auth_url = http://${IP_CONTROLLER_MGMT}:5000
memcached_servers = ${MEMCACHED_HOST}:${MEMCACHED_PORT}
auth_type = password
project_domain_name = ${OS_PROJECT_DOMAIN_NAME}
user_domain_name = ${OS_USER_DOMAIN_NAME}
project_name = service
username = placement
password = ${PLACEMENT_PASS}
insecure = false

[placement_database]
connection = mysql+pymysql://${PLACEMENT_DB_USER}:${PLACEMENT_DB_PASS}@${DB_HOST}/placement
EOF
    
    log_info "Synchronizing databases..."
    su -s /bin/sh -c "placement-manage db sync" placement
    su -s /bin/sh -c "nova-manage api_db sync" nova
    
    log_info "Registering cell0 database..."
    su -s /bin/sh -c "nova-manage cell_v2 map_cell0" nova || log_warn "cell0 may already be mapped"
    
    log_info "Creating cell1..."
    su -s /bin/sh -c "nova-manage cell_v2 create_cell --name=cell1 --verbose" nova || log_warn "cell1 may already exist"
    
    log_info "Populating nova database..."
    su -s /bin/sh -c "nova-manage db sync" nova
    
    log_info "Verifying cells..."
    nova-manage cell_v2 list_cells
    
    log_info "Restarting Nova services..."
    systemctl restart nova-api nova-conductor nova-novncproxy nova-scheduler
    systemctl enable nova-api nova-conductor nova-novncproxy nova-scheduler
    
    # Restart Apache for Placement
    systemctl restart apache2
    
    log_success "Nova controller components installed"
}

# ============================================================================
# STEP 8: INSTALL AND CONFIGURE HORIZON
# ============================================================================

install_horizon() {
    log_info "========== STEP 8: Install and Configure Horizon =========="
    
    log_info "Installing Horizon packages..."
    apt-get install -y openstack-dashboard
    
    log_info "Configuring Horizon..."
    backup_file /etc/openstack-dashboard/local_settings.py
    
    # Update specific settings in the existing file
    SETTINGS_FILE="/etc/openstack-dashboard/local_settings.py"
    
    # Update OPENSTACK_HOST
    sed -i "s/^OPENSTACK_HOST = .*/OPENSTACK_HOST = \"${IP_CONTROLLER_PUBLIC}\"/" "$SETTINGS_FILE"
    
    # Ensure ALLOWED_HOSTS allows all
    if ! grep -q "ALLOWED_HOSTS = \['\*'\]" "$SETTINGS_FILE"; then
        sed -i "s/^ALLOWED_HOSTS = .*/ALLOWED_HOSTS = ['\*']/" "$SETTINGS_FILE"
    fi
    
    # Update Keystone URL
    sed -i "s|^OPENSTACK_KEYSTONE_URL = .*|OPENSTACK_KEYSTONE_URL = \"http://${IP_CONTROLLER_PUBLIC}:5000/v3\"|" "$SETTINGS_FILE"
    
    # Update OPENSTACK_KEYSTONE_DEFAULT_ROLE
    sed -i "s/^OPENSTACK_KEYSTONE_DEFAULT_ROLE = .*/OPENSTACK_KEYSTONE_DEFAULT_ROLE = \"user\"/" "$SETTINGS_FILE"
    
    # Enable multidomain support
    if ! grep -q "OPENSTACK_KEYSTONE_MULTIDOMAIN_SUPPORT" "$SETTINGS_FILE"; then
        echo "OPENSTACK_KEYSTONE_MULTIDOMAIN_SUPPORT = True" >> "$SETTINGS_FILE"
    else
        sed -i "s/^OPENSTACK_KEYSTONE_MULTIDOMAIN_SUPPORT = .*/OPENSTACK_KEYSTONE_MULTIDOMAIN_SUPPORT = True/" "$SETTINGS_FILE"
    fi
    
    # Update timezone
    sed -i "s/^TIME_ZONE = .*/TIME_ZONE = \"${TIMEZONE}\"/" "$SETTINGS_FILE"
    
    # Configure memcached for session backend
    cat >> "$SETTINGS_FILE" << EOF

# Session engine using memcached
SESSION_ENGINE = 'django.contrib.sessions.backends.cache'
CACHES = {
    'default': {
        'BACKEND': 'django.core.cache.backends.memcached.MemcachedCache',
        'LOCATION': '${IP_CONTROLLER_MGMT}:${MEMCACHED_PORT}',
    }
}

OPENSTACK_API_VERSIONS = {
    "identity": 3,
}

OPENSTACK_KEYSTONE_DEFAULT_DOMAIN = '${OS_PROJECT_DOMAIN_NAME}'
EOF
    
    log_info "Adding WSGI Application Group..."
    backup_file /etc/apache2/conf-available/openstack-dashboard.conf
    if ! grep -q "WSGIApplicationGroup" /etc/apache2/conf-available/openstack-dashboard.conf; then
        echo "WSGIApplicationGroup %{GLOBAL}" >> /etc/apache2/conf-available/openstack-dashboard.conf
    fi
    
    log_info "Reloading Apache..."
    systemctl reload apache2
    
    log_success "Horizon installed and configured"
    log_info "Dashboard available at: http://${IP_CONTROLLER_PUBLIC}/horizon"
    log_info "Login with: admin / ${KEYSTONE_ADMIN_PASS}"
}

# ============================================================================
# STEP 9: VERIFICATION
# ============================================================================

verify_installation() {
    log_info "========== STEP 9: Verification =========="
    
    source /root/admin-openrc
    
    log_info "Verifying Keystone..."
    openstack token issue || log_error "Keystone token issue failed"
    
    log_info "Listing services..."
    openstack service list
    
    log_info "Listing endpoints..."
    openstack endpoint list
    
    log_info "Listing users..."
    openstack user list
    
    log_info "Verifying Nova compute services..."
    openstack compute service list || log_warn "No compute services yet (expected until compute node is configured)"
    
    log_info "Checking Neutron server status..."
    systemctl status neutron-server --no-pager -l || true
    
    log_success "Verification completed"
}

# ============================================================================
# STEP 10: INSTALL OPENSTACK CLIENT
# ============================================================================

install_openstack_client() {
    log_info "========== Installing OpenStack Client =========="
    apt-get install -y python3-openstackclient
    log_success "OpenStack client installed"
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

main() {
    log_info "Starting OpenStack Yoga Controller Node Installation..."
    
    check_root
    load_config
    
    prepare_os
    configure_hosts
    
    install_prerequisites
    configure_mariadb
    configure_rabbitmq
    configure_memcached
    configure_sysctl
    
    install_openstack_client
    
    install_keystone
    configure_keystone_users
    
    install_glance
    verify_glance
    
    install_neutron_controller
    install_nova_controller
    install_horizon
    
    verify_installation
    
    echo ""
    echo "============================================================================"
    echo "OpenStack Yoga Controller Node Installation COMPLETED"
    echo "============================================================================"
    echo ""
    echo "Admin credentials saved to: /root/admin-openrc"
    echo "To use: source /root/admin-openrc"
    echo ""
    echo "Dashboard URL: http://${IP_CONTROLLER_PUBLIC}/horizon"
    echo "Login: admin / ${KEYSTONE_ADMIN_PASS}"
    echo ""
    echo "NEXT STEPS:"
    echo "1. Run neutron.sh on the neutron/network node"
    echo "2. Run compute.sh on compute node(s)"
    echo "3. After compute node is ready, run on controller:"
    echo "   su -s /bin/sh -c \"nova-manage cell_v2 discover_hosts --verbose\" nova"
    echo ""
    echo "Log file: ${LOG_FILE}"
    echo "============================================================================"
}

# Run main function
main "$@"
