/* The cluster model: editable cluster.env values, validation, template rendering (envsubst-style),
   and the install steps each script runs, in its real order with its real log lines. */
(function (root) {
  "use strict";
  var SRC = root.OSX_SOURCES;

  var FIELDS = [
    { group: "Nodes", key: "HOST_CONTROLLER", label: "Controller hostname", def: "controller01" },
    { group: "Nodes", key: "HOST_NEUTRON", label: "Network node hostname", def: "neutron01" },
    { group: "Nodes", key: "HOST_COMPUTE", label: "Compute hostname", def: "compute01" },
    { group: "Nodes", key: "DOMAIN_NAME", label: "Domain (optional)", def: "moin.com", optional: true },
    { group: "Networks", key: "MGMT_NETWORK", label: "Management network", def: "100.100.100.0/24", cidr: true },
    { group: "Networks", key: "PROVIDER_NETWORK", label: "Provider network", def: "192.168.116.0/24", cidr: true, virtual: true },
    { group: "Addresses", key: "IP_CONTROLLER_MGMT", label: "Controller, management", def: "100.100.100.1", ip: "mgmt" },
    { group: "Addresses", key: "IP_CONTROLLER_PUBLIC", label: "Controller, provider", def: "192.168.116.130", ip: "provider" },
    { group: "Addresses", key: "IP_NEUTRON_MGMT", label: "Network node, management", def: "100.100.100.3", ip: "mgmt" },
    { group: "Addresses", key: "IP_NEUTRON_PUBLIC", label: "Network node, provider", def: "192.168.116.134", ip: "provider" },
    { group: "Addresses", key: "IP_COMPUTE_MGMT", label: "Compute, management", def: "100.100.100.2", ip: "mgmt" },
    { group: "Addresses", key: "IP_COMPUTE_PUBLIC", label: "Compute, provider", def: "192.168.116.132", ip: "provider" },
    { group: "Interfaces", key: "IFACE_CONTROLLER_MGMT", label: "Controller, management", def: "ens33", iface: true },
    { group: "Interfaces", key: "IFACE_CONTROLLER_PUBLIC", label: "Controller, provider", def: "ens34", iface: true },
    { group: "Interfaces", key: "IFACE_NEUTRON_MGMT", label: "Network node, management", def: "ens33", iface: true },
    { group: "Interfaces", key: "IFACE_NEUTRON_PUBLIC", label: "Network node, provider (goes into br-ex)", def: "ens34", iface: true },
    { group: "Interfaces", key: "IFACE_COMPUTE_MGMT", label: "Compute, management", def: "ens33", iface: true },
    { group: "Interfaces", key: "IFACE_COMPUTE_PUBLIC", label: "Compute, provider", def: "ens34", iface: true },
    { group: "Secrets", key: "KEYSTONE_ADMIN_PASS", label: "Keystone admin", def: "admin_pass", secret: true },
    { group: "Secrets", key: "DB_ROOT_PASS", label: "MariaDB root", def: "CHANGE_ME_DB_ROOT", secret: true },
    { group: "Secrets", key: "RABBIT_PASS", label: "RabbitMQ", def: "rabbit", secret: true },
    { group: "Secrets", key: "SERVICE_PASS", label: "Service accounts", def: "service_pass", secret: true },
    { group: "Secrets", key: "METADATA_SECRET", label: "Metadata proxy", def: "metadata_secret", secret: true }
  ];
  var DEFAULTS = {}; FIELDS.forEach(function (f) { DEFAULTS[f.key] = f.def; });

  /* ---------- addresses ---------- */
  function ip2n(ip) { var p = String(ip).trim().split("."); if (p.length !== 4) return null; var n = 0; for (var i = 0; i < 4; i++) { if (!/^\d{1,3}$/.test(p[i]) || +p[i] > 255) return null; n = n * 256 + +p[i]; } return n; }
  function cidr(s) { var m = String(s).trim().match(/^([\d.]+)\/(\d{1,2})$/); if (!m || +m[2] > 32) return null; var n = ip2n(m[1]); if (n === null) return null; var bits = +m[2], mask = bits === 0 ? 0 : (0xffffffff << (32 - bits)) >>> 0; return { net: (n & mask) >>> 0, mask: mask, bits: bits, base: n }; }
  function inNet(ip, c) { var n = ip2n(ip); return n !== null && c && ((n & c.mask) >>> 0) === c.net; }

  function validate(v) {
    var issues = {}, warn = {}, c = { mgmt: cidr(v.MGMT_NETWORK), provider: cidr(v.PROVIDER_NETWORK) };
    FIELDS.forEach(function (f) {
      var val = String(v[f.key] == null ? "" : v[f.key]).trim();
      if (!val && !f.optional) { issues[f.key] = "Required"; return; }
      if (f.cidr && !c[f.key === "MGMT_NETWORK" ? "mgmt" : "provider"]) issues[f.key] = "Use a.b.c.d/nn";
      if (f.ip) { if (ip2n(val) === null) issues[f.key] = "Not an IPv4 address"; else if (c[f.ip] && !inNet(val, c[f.ip])) issues[f.key] = "Outside " + (f.ip === "mgmt" ? v.MGMT_NETWORK : v.PROVIDER_NETWORK); }
      if (f.iface && !/^[a-zA-Z0-9._-]{1,15}$/.test(val)) issues[f.key] = "Interface names are up to 15 letters, digits, . _ -";
      if (["HOST_CONTROLLER", "HOST_NEUTRON", "HOST_COMPUTE"].indexOf(f.key) >= 0 && !/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/i.test(val)) issues[f.key] = "Letters, digits and hyphens only";
      if (f.secret && val === f.def) warn[f.key] = "Still the repository default";
      else if (f.secret && val.length < 10) warn[f.key] = "Short; 10 or more characters is safer";
      if (f.key === "RABBIT_PASS" && /[@:\/#?%]/.test(val)) issues[f.key] = "No @ : / # ? %: it goes unescaped into rabbit://user:pass@host";
      if (f.secret && /["`$\\]/.test(val)) issues[f.key] = "Avoid \" ` $ and \\ : the value is sourced by bash and written into config files";
    });
    var ips = FIELDS.filter(function (f) { return f.ip; }), seen = {};
    ips.forEach(function (f) { var val = String(v[f.key]).trim(); if (seen[val] && !issues[f.key]) issues[f.key] = "Same as " + seen[val]; else seen[val] = f.label; });
    var hosts = ["HOST_CONTROLLER", "HOST_NEUTRON", "HOST_COMPUTE"], hs = {};
    hosts.forEach(function (k) { var val = String(v[k]).toLowerCase(); if (hs[val] && !issues[k]) issues[k] = "Hostnames must differ"; hs[val] = 1; });
    if (c.mgmt && c.provider && (c.mgmt.net & c.provider.mask) >>> 0 === c.provider.net) warn.MGMT_NETWORK = "The two networks overlap";
    if (String(v.IFACE_NEUTRON_MGMT) === String(v.IFACE_NEUTRON_PUBLIC)) issues.IFACE_NEUTRON_PUBLIC = "Must be a second NIC: it is moved into br-ex";
    return { issues: issues, warn: warn, ok: !Object.keys(issues).length };
  }

  /* ---------- rendering ---------- */
  function envFor(v, node) {
    var e = Object.assign({}, v);
    e.DB_HOST = e.RABBIT_HOST = e.MEMCACHED_HOST = e.METADATA_HOST = v.IP_CONTROLLER_MGMT;
    e.MEMCACHED_PORT = "11211"; e.METADATA_PORT = "8775"; e.RABBIT_USER = "openstack";
    e.NOVA_DB_USER = "novaUser"; e.NOVA_DB_PASS = "novaPass";
    e.GLANCE_PASS = e.NOVA_PASS = e.NEUTRON_PASS = e.PLACEMENT_PASS = v.SERVICE_PASS;
    e.VNC_PROXY_HOST = v.IP_CONTROLLER_PUBLIC; e.VNC_PROXY_PORT = "6080";
    e.OS_AUTH_URL_PUBLIC = "http://" + v.IP_CONTROLLER_PUBLIC + ":5000/v3";
    e.OS_PROJECT_DOMAIN_NAME = e.OS_USER_DOMAIN_NAME = "default"; e.REGION_NAME = "RegionOne";
    e.ML2_TYPE_DRIVERS = "flat,vlan,vxlan,gre"; e.ML2_TENANT_NETWORK_TYPES = "vxlan"; e.ML2_MECHANISM_DRIVERS = "openvswitch,l2population"; e.ML2_EXTENSION_DRIVERS = "port_security";
    e.PHYSNET_NAME = "physnet1"; e.OVS_BRIDGE_EXTERNAL = "br-ex"; e.OVS_BRIDGE_INTERNAL = "br-int";
    e.VXLAN_VNI_RANGE_START = "1"; e.VXLAN_VNI_RANGE_END = "1000"; e.GRE_TUNNEL_ID_START = "1"; e.GRE_TUNNEL_ID_END = "1000";
    if (node === "compute") { e.MY_IP = v.IP_COMPUTE_MGMT; e.LOCAL_TUNNEL_IP = v.IP_COMPUTE_MGMT; }
    if (node === "neutron") e.LOCAL_TUNNEL_IP = v.IP_NEUTRON_MGMT;
    return e;
  }
  function envsubst(text, env) { // returns html with substituted values marked
    var esc = function (s) { return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); };
    var out = "", re = /\$\{([A-Z0-9_]+)\}/g, last = 0, m;
    while ((m = re.exec(text))) { out += esc(text.slice(last, m.index)) + '<mark title="${' + m[1] + '}">' + esc(env[m[1]] == null ? "" : env[m[1]]) + "</mark>"; last = re.lastIndex; }
    return out + esc(text.slice(last));
  }
  var FILES = [
    { name: "cluster.env", node: "all", path: "configs/cluster.env" },
    { name: "ml2_conf.ini", node: "controller", path: "/etc/neutron/plugins/ml2/ml2_conf.ini" },
    { name: "openvswitch_agent.ini", node: "neutron", path: "/etc/neutron/plugins/ml2/openvswitch_agent.ini (network node)" },
    { name: "openvswitch_agent_compute.ini", node: "compute", path: "/etc/neutron/plugins/ml2/openvswitch_agent.ini (compute)" },
    { name: "l3_agent.ini", node: "neutron", path: "/etc/neutron/l3_agent.ini" },
    { name: "metadata_agent.ini", node: "neutron", path: "/etc/neutron/metadata_agent.ini" },
    { name: "nova-compute.conf", node: "compute", path: "/etc/nova/nova.conf (compute)" },
    { name: "admin-openrc.sh", node: "controller", path: "/root/admin-openrc" }
  ];
  function clusterEnvText(v) {
    var t = SRC["cluster.env"];
    Object.keys(v).forEach(function (k) { if (k === "PROVIDER_NETWORK") return; t = t.replace(new RegExp("^" + k + '="[^"\\n]*"', "m"), k + '="' + String(v[k]).replace(/"/g, "") + '"'); });
    return t;
  }
  function render(name, v) {
    var esc = function (s) { return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); };
    if (name === "cluster.env") {
      var t = clusterEnvText(v);
      return esc(t).replace(/^([A-Z_]+)=&quot;([^\n]*?)&quot;/gm, function (all, k, val) { return v.hasOwnProperty(k) && v[k] !== DEFAULTS[k] ? k + '=&quot;<mark>' + val + "</mark>&quot;" : all; });
    }
    var f = FILES.filter(function (x) { return x.name === name; })[0];
    return envsubst(SRC.templates[name.replace("-compute.conf", "-compute.conf")], envFor(v, f.node));
  }

  /* ---------- install steps (main() order and log lines of each script) ---------- */
  function steps(v) {
    var H = function (k) { return v[k]; };
    return {
      controller: [
        ["Base OS", ["Updating package lists...", "Installing software-properties-common...", "Adding OpenStack Yoga repository...", "Updating package lists after adding repository...", "Installing cpu-checker...", "Checking KVM support...", "OK Base OS preparation completed"], []],
        ["Hosts file", ["Setting hostname to " + H("HOST_CONTROLLER") + "...", "Verifying FQDN...", "OK Hosts configuration completed"], []],
        ["Prerequisites", ["Installing MariaDB, RabbitMQ, and Memcached...", "Configuring MariaDB...", "Restarting MariaDB...", "Securing MariaDB installation...", "OK MariaDB configured", "Adding RabbitMQ user openstack...", "Setting RabbitMQ permissions...", "OK RabbitMQ configured", "Restarting Memcached...", "OK Memcached configured", "Applying sysctl settings...", "OK Sysctl configuration completed"], ["mariadb", "rabbitmq", "memcached"]],
        ["Keystone", ["Installing Keystone packages...", "Creating Keystone database...", "Synchronizing Keystone database...", "Initializing Fernet keys...", "Bootstrapping Keystone...", "Configuring Apache for Keystone...", "OK Keystone installed and configured", "Creating admin credentials file...", "Creating service project...", "Creating demo project...", "OK Keystone users configured"], ["keystone"]],
        ["Glance", ["Creating Glance user...", "Creating Glance endpoints...", "Installing Glance packages...", "Synchronizing Glance database...", "OK Glance installed and configured", "Downloading Cirros test image...", "Uploading Cirros image to Glance...", "OK Glance verification completed"], ["glance"]],
        ["Neutron server", ["Creating Neutron user...", "Creating Neutron endpoints...", "Installing Neutron server packages...", "Configuring Neutron ML2 plugin...", "Synchronizing Neutron database...", "Restarting Neutron server...", "OK Neutron controller components installed"], ["neutron-server"]],
        ["Nova + Placement", ["Creating Nova user...", "Creating Nova endpoints...", "Creating Placement endpoints...", "Installing Nova packages...", "Configuring Nova...", "Configuring Placement...", "Synchronizing databases...", "Registering cell0 database...", "Creating cell1...", "Populating nova database...", "Restarting Nova services...", "OK Nova controller components installed"], ["nova-api", "placement", "novncproxy"]],
        ["Horizon", ["Installing Horizon packages...", "Configuring Horizon...", "Reloading Apache...", "OK Horizon installed and configured", "Dashboard available at: http://" + H("IP_CONTROLLER_PUBLIC") + "/horizon"], ["horizon"]],
        ["Verify", ["Verifying Keystone...", "Listing services...", "Listing endpoints...", "OK Verification completed"], []]
      ],
      neutron: [
        ["Base OS", ["Updating package lists...", "Adding OpenStack Yoga repository...", "Upgrading packages...", "WARN KVM acceleration not available (OK for network node)", "OK Base OS preparation completed"], []],
        ["Hosts, NTP, sysctl", ["Setting hostname to " + H("HOST_NEUTRON") + "...", "Installing NTP...", "OK NTP configured", "Applying sysctl settings...", "OK Sysctl configuration completed"], []],
        ["Open vSwitch", ["Installing Open vSwitch...", "Created bridge br-ex", "Created bridge br-int", "WARN Adding " + H("IFACE_NEUTRON_PUBLIC") + " to br-ex...", "WARN This may require network reconfiguration!", "Added port " + H("IFACE_NEUTRON_PUBLIC") + " to br-ex", "OK OVS bridges configured"], ["ovs"]],
        ["Neutron agents", ["Installing Neutron packages...", "Configuring /etc/neutron/neutron.conf...", "Configuring OVS Agent...", "Configuring L3 Agent...", "Configuring DHCP Agent...", "Creating dnsmasq configuration...", "Configuring Metadata Agent...", "OK Metadata Agent configured"], []],
        ["Restart services", ["Restarting Neutron OVS Agent...", "Restarting Neutron L3 Agent...", "Restarting Neutron DHCP Agent...", "Restarting Neutron Metadata Agent...", "OK All Neutron services restarted"], ["ovs-agent", "l3-agent", "dhcp-agent", "metadata-agent"]],
        ["Verify", ["Checking Neutron OVS Agent status...", "Checking OVS status...", "OK Verification completed"], []]
      ],
      compute: [
        ["Base OS", ["Updating package lists...", "Adding OpenStack Yoga repository...", "Upgrading packages...", "Checking KVM support...", "OK KVM acceleration is available", "OK Base OS preparation completed"], []],
        ["Hosts, NTP, sysctl", ["Setting hostname to " + H("HOST_COMPUTE") + "...", "Installing NTP...", "OK NTP configured", "OK Sysctl configuration completed"], []],
        ["Open vSwitch", ["Installing Open vSwitch...", "Created bridge br-int", "OK Open vSwitch installed and configured"], ["ovs"]],
        ["KVM + libvirt", ["Installing KVM and Libvirt packages...", "Configuring QEMU cgroup device ACL...", "Removing default libvirt network...", "Configuring libvirt for live migration...", "Restarting libvirt service...", "OK KVM/Libvirt installed and configured"], ["libvirt"]],
        ["Neutron agent", ["Installing Neutron OVS Agent...", "Configuring Neutron Agent...", "Restarting Neutron OVS Agent...", "OK Neutron Agent configured"], ["ovs-agent"]],
        ["Nova compute", ["Installing Nova Compute packages...", "Configuring Nova Compute...", "Configuring nova-compute.conf for virtualization type...", "Restarting Nova Compute...", "OK Nova Compute configured (virt_type: kvm)"], ["nova-compute"]],
        ["Verify", ["Checking Nova Compute status...", "Checking libvirt status...", "IMPORTANT: Run the following on the CONTROLLER node to discover this compute host:", "  su -s /bin/sh -c \"nova-manage cell_v2 discover_hosts --verbose\" nova", "OK Verification completed"], []]
      ]
    };
  }
  var SERVICES = {
    controller: [["mariadb", "MariaDB", 3306], ["rabbitmq", "RabbitMQ", 5672], ["memcached", "Memcached", 11211], ["keystone", "Keystone", 5000], ["glance", "Glance", 9292], ["neutron-server", "Neutron server", 9696], ["nova-api", "Nova API", 8774], ["placement", "Placement", 8778], ["novncproxy", "noVNC proxy", 6080], ["horizon", "Horizon", 80]],
    neutron: [["ovs", "Open vSwitch", null], ["ovs-agent", "OVS agent", 4789], ["l3-agent", "L3 agent", null], ["dhcp-agent", "DHCP agent", null], ["metadata-agent", "Metadata agent", null]],
    compute: [["ovs", "Open vSwitch", null], ["libvirt", "libvirt", 16509], ["ovs-agent", "OVS agent", 4789], ["nova-compute", "Nova compute", null]]
  };

  var api = { FIELDS: FIELDS, DEFAULTS: DEFAULTS, validate: validate, render: render, FILES: FILES, clusterEnvText: clusterEnvText, steps: steps, SERVICES: SERVICES, cidr: cidr, inNet: inNet, ip2n: ip2n };
  if (typeof module !== "undefined" && module.exports) module.exports = api; else root.OSX = api;
})(typeof window !== "undefined" ? window : globalThis);
