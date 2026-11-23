/* OpenStack three-node lab site */
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var M = window.OSX, reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }
  function store(k, val) { try { if (val === undefined) return localStorage.getItem(k); localStorage.setItem(k, val); } catch (e) { return null; } }

  var v = Object.assign({}, M.DEFAULTS); try { Object.assign(v, JSON.parse(store("osx-config") || "{}")); } catch (e) {}
  var NODES = ["controller", "neutron", "compute"];
  var ROLE = { controller: "Controller", neutron: "Network node", compute: "Compute node" };
  function host(n) { return v[{ controller: "HOST_CONTROLLER", neutron: "HOST_NEUTRON", compute: "HOST_COMPUTE" }[n]]; }
  function ip(n, net) { return v["IP_" + n.toUpperCase() + (net === "mgmt" ? "_MGMT" : "_PUBLIC")]; }
  function nic(n, net) { return v["IFACE_" + n.toUpperCase() + (net === "mgmt" ? "_MGMT" : "_PUBLIC")]; }

  /* ---------- tab icon: three nodes, lit by install state ---------- */
  function icon(state) {
    var dots = { idle: ["#6f9dff", "#b28bff", "#ff8a5e"], run: ["#f3bd55", "#f3bd55", "#f3bd55"], ok: ["#4fd497", "#4fd497", "#4fd497"], bad: ["#ff7f76", "#ff7f76", "#ff7f76"] }[state];
    var s = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect x="2" y="2" width="60" height="60" rx="14" fill="#0b1424"/>';
    [12, 27, 42].forEach(function (y, i) { s += '<rect x="12" y="' + y + '" width="40" height="11" rx="3.5" fill="#e6edf8"/><circle cx="20" cy="' + (y + 5.5) + '" r="3" fill="' + dots[i] + '"/><rect x="27" y="' + (y + 4.3) + '" width="18" height="2.4" rx="1.2" fill="#9fb0c8"/>'; });
    $("favicon").href = state === "idle" ? "favicon.svg" : "data:image/svg+xml," + encodeURIComponent(s + "</svg>");
  }

  /* ---------- topology ---------- */
  var SVC_LIST = {
    controller: ["MariaDB, RabbitMQ, Memcached", "Keystone, Glance, Placement", "Nova API, scheduler, noVNC", "Neutron server (ML2)", "Horizon dashboard"],
    neutron: ["Open vSwitch: br-int, br-ex", "OVS agent (VXLAN endpoint)", "L3 agent: routers, NAT", "DHCP agent (dnsmasq)", "Metadata agent"],
    compute: ["KVM, QEMU and libvirt", "Nova compute", "Open vSwitch: br-int", "OVS agent (VXLAN endpoint)"]
  };
  var installState = { controller: "idle", neutron: "idle", compute: "idle", discovered: false };
  function drawTopo() {
    var W = 1000, H = 430, X = { controller: 25, neutron: 375, compute: 725 }, BW = 250, BY = 130, BH = 190, ym = 52, yp = 392;
    var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" role="img" aria-label="Topology: controller, network and compute nodes on the management network ' + esc(v.MGMT_NETWORK) + ' and the provider network ' + esc(v.PROVIDER_NETWORK) + ', with a VXLAN tunnel between network and compute.">';
    s += '<defs><path id="mg" d="M20 ' + ym + ' H980"/><path id="pv" d="M20 ' + yp + ' H980"/><path id="vx" d="M' + (X.neutron + BW) + ' 225 H' + X.compute + '"/></defs>';
    s += '<line x1="20" x2="980" y1="' + ym + '" y2="' + ym + '" stroke="var(--mgmt)" stroke-width="4" stroke-linecap="round"/><text x="24" y="' + (ym - 14) + '" font-size="13" font-family="var(--mono)" fill="var(--mgmt)">management ' + esc(v.MGMT_NETWORK) + '</text>';
    s += '<line x1="20" x2="980" y1="' + yp + '" y2="' + yp + '" stroke="var(--prov)" stroke-width="4" stroke-linecap="round"/><text x="24" y="' + (yp + 26) + '" font-size="13" font-family="var(--mono)" fill="var(--prov)">provider ' + esc(v.PROVIDER_NETWORK) + '</text>';
    NODES.forEach(function (n) {
      var x = X[n], st = installState[n], col = st === "done" ? "var(--ok)" : st === "fail" ? "var(--bad)" : st === "running" ? "var(--warn)" : "var(--line)";
      s += '<line x1="' + (x + 70) + '" x2="' + (x + 70) + '" y1="' + ym + '" y2="' + BY + '" stroke="var(--mgmt)" stroke-width="2.5"/><text x="' + (x + 78) + '" y="' + (ym + 40) + '" font-size="12" font-family="var(--mono)" fill="var(--mgmt)">' + esc(nic(n, "mgmt")) + ' ' + esc(ip(n, "mgmt")) + '</text>';
      s += '<line x1="' + (x + 70) + '" x2="' + (x + 70) + '" y1="' + (BY + BH) + '" y2="' + yp + '" stroke="var(--prov)" stroke-width="2.5"/><text x="' + (x + 78) + '" y="' + (yp - 30) + '" font-size="12" font-family="var(--mono)" fill="var(--prov)">' + esc(nic(n, "prov")) + ' ' + esc(ip(n, "prov")) + (n === "neutron" ? ' via br-ex' : '') + '</text>';
      s += '<g class="node-g" data-n="' + n + '" tabindex="0" role="button" aria-label="' + ROLE[n] + ' ' + esc(host(n)) + '"><rect class="box" x="' + x + '" y="' + BY + '" width="' + BW + '" height="' + BH + '" rx="16" fill="var(--surface)" stroke="' + col + '" stroke-width="1.6"/>';
      s += '<text x="' + (x + 18) + '" y="' + (BY + 30) + '" font-size="17" font-weight="700" fill="var(--ink)">' + esc(host(n)) + '</text><text x="' + (x + 18) + '" y="' + (BY + 50) + '" font-size="12.5" fill="var(--ink-3)">' + ROLE[n] + (st !== "idle" ? ", " + (st === "done" ? "installed" : st === "fail" ? "agents waiting" : "installing") : "") + '</text>';
      SVC_LIST[n].forEach(function (t, i) { s += '<text x="' + (x + 18) + '" y="' + (BY + 80 + i * 21) + '" font-size="12.5" font-family="var(--mono)" fill="var(--ink-2)">' + esc(t) + '</text>'; });
      s += '</g>';
    });
    s += '<line x1="' + (X.neutron + BW) + '" x2="' + X.compute + '" y1="225" y2="225" stroke="var(--vx)" stroke-width="10" stroke-linecap="round" opacity=".18"/><use href="#vx" fill="none" stroke="var(--vx)" stroke-width="2.5" stroke-dasharray="6 5"/><text x="' + (X.neutron + BW + X.compute) / 2 + '" y="210" text-anchor="middle" font-size="12" font-weight="700" font-family="var(--mono)" fill="var(--vx)">VXLAN</text><text x="' + (X.neutron + BW + X.compute) / 2 + '" y="248" text-anchor="middle" font-size="11" font-family="var(--mono)" fill="var(--vx)">UDP 4789</text>';
    if (!reduced) {
      [["mg", "var(--mgmt)", 6, 0], ["mg", "var(--mgmt)", 6, 2.3], ["pv", "var(--prov)", 7, 1], ["vx", "var(--vx)", 1.6, 0], ["vx", "var(--vx)", 1.6, .8]].forEach(function (p) {
        s += '<circle r="5" fill="' + p[1] + '" opacity="0"><set attributeName="opacity" to="1" begin="' + p[3] + 's"/><animateMotion dur="' + p[2] + 's" begin="' + p[3] + 's" repeatCount="indefinite"' + (p[0] === "mg" && p[3] ? ' keyPoints="1;0" keyTimes="0;1" calcMode="linear"' : "") + '><mpath href="#' + p[0] + '"/></animateMotion></circle>';
      });
    }
    $("topo").innerHTML = s + "</svg>";
  }
  function tipFor(n, x, y) {
    var t = $("tip"), card = $("topo-card").getBoundingClientRect();
    t.innerHTML = '<b>' + esc(host(n)) + '</b><span class="chip mgmt">' + esc(ip(n, "mgmt")) + '</span> <span class="chip prov">' + esc(ip(n, "prov")) + '</span><ul>' + SVC_LIST[n].map(function (s) { return "<li>" + esc(s) + "</li>"; }).join("") + '</ul><p class="note" style="margin-top:6px">Script: <code>scripts/' + n + '.sh</code></p>';
    t.hidden = false;
    var left = Math.min(card.width - 296, Math.max(8, x - card.left - 140)), top = y - card.top + 18;
    t.style.left = left + "px"; t.style.top = top + "px";
  }
  $("topo").addEventListener("pointermove", function (e) { var g = e.target.closest(".node-g"); if (g) tipFor(g.dataset.n, e.clientX, e.clientY); else $("tip").hidden = true; });
  $("topo").addEventListener("pointerleave", function () { $("tip").hidden = true; });
  $("topo").addEventListener("focusin", function (e) { var g = e.target.closest(".node-g"); if (g) { var r = g.getBoundingClientRect(); tipFor(g.dataset.n, r.left + r.width / 2, r.bottom - 40); } });
  $("topo").addEventListener("focusout", function () { $("tip").hidden = true; });

  /* ---------- configure ---------- */
  var groups = []; M.FIELDS.forEach(function (f) { if (groups.indexOf(f.group) < 0) groups.push(f.group); });
  $("form").innerHTML = groups.map(function (g) {
    return '<div class="fgroup"><h3>' + g + '</h3><div class="fgrid">' + M.FIELDS.filter(function (f) { return f.group === g; }).map(function (f) {
      return '<div class="field" id="f-' + f.key + '"><label for="i-' + f.key + '">' + esc(f.label) + '</label><input id="i-' + f.key + '" data-k="' + f.key + '" value="' + esc(v[f.key]) + '" autocomplete="off" spellcheck="false"' + (f.secret ? ' type="text"' : "") + '><small></small></div>';
    }).join("") + "</div></div>";
  }).join("") + '<div class="form-actions"><button class="btn primary" id="dl" type="button">Download cluster.env</button><button class="btn small" id="reset-cfg" type="button">Repository defaults</button><span class="status-line" id="cfg-status"></span></div>';
  var curFile = "cluster.env";
  $("ptabs").innerHTML = M.FILES.map(function (f) { return '<button type="button" role="tab" data-f="' + f.name + '">' + f.name + '</button>'; }).join("");
  $("ptabs").addEventListener("click", function (e) { var b = e.target.closest("button"); if (b) { curFile = b.dataset.f; renderPreview(); } });
  function renderPreview() {
    document.querySelectorAll("#ptabs button").forEach(function (b) { b.setAttribute("aria-selected", String(b.dataset.f === curFile)); });
    var f = M.FILES.filter(function (x) { return x.name === curFile; })[0];
    $("ppath").textContent = f.path + (f.node !== "all" ? ", on " + host(f.node) : "") + ". Highlighted values come from your settings.";
    $("ptext").innerHTML = M.render(curFile, v);
  }
  var lastCheck = M.validate(v);
  function refreshForm() {
    lastCheck = M.validate(v);
    M.FIELDS.forEach(function (f) {
      var el = $("f-" + f.key), bad = lastCheck.issues[f.key], w = lastCheck.warn[f.key];
      el.className = "field" + (bad ? " bad" : w ? " warn" : ""); el.querySelector("small").textContent = bad || w || "";
    });
    var nb = Object.keys(lastCheck.issues).length, nw = Object.keys(lastCheck.warn).length;
    $("cfg-status").innerHTML = nb ? '<span class="chip bad">' + nb + (nb === 1 ? " problem" : " problems") + '</span>' : '<span class="chip ok">valid</span>' + (nw ? ' <span class="chip warn">' + nw + (nw === 1 ? " warning" : " warnings") + '</span>' : "");
    $("dl").disabled = nb > 0;
  }
  var rt;
  $("form").addEventListener("input", function (e) {
    var k = e.target.dataset.k; if (!k) return;
    v[k] = e.target.value; store("osx-config", JSON.stringify(v)); refreshForm();
    clearTimeout(rt); rt = setTimeout(function () { drawTopo(); renderPreview(); renderPorts(); renderDoctor(); renderLaunchCmds(); }, 120);
  });
  $("dl").addEventListener("click", function () {
    var blob = new Blob([M.clusterEnvText(v)], { type: "text/plain" }), a = document.createElement("a");
    a.href = URL.createObjectURL(blob); a.download = "cluster.env"; document.body.appendChild(a); a.click(); setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 500);
  });
  $("reset-cfg").addEventListener("click", function () {
    v = Object.assign({}, M.DEFAULTS); store("osx-config", JSON.stringify(v));
    M.FIELDS.forEach(function (f) { $("i-" + f.key).value = v[f.key]; }); refreshForm(); drawTopo(); renderPreview(); renderPorts(); renderDoctor(); renderLaunchCmds();
  });

  /* ---------- install replay ---------- */
  var speed = 3, timers = { controller: null, neutron: null, compute: null }, runningAll = false;
  function ts() { var d = new Date(); return [d.getHours(), d.getMinutes(), d.getSeconds()].map(function (x) { return String(x).padStart(2, "0"); }).join(":"); }
  $("nodes").innerHTML = NODES.map(function (n) {
    return '<div class="card ncard" id="n-' + n + '"><div class="nhead"><div><b id="h-' + n + '"></b><span id="ip-' + n + '"></span></div><span class="chip" id="st-' + n + '">not installed</span></div><div class="prog"><i id="pg-' + n + '"></i></div><pre class="term" id="t-' + n + '" aria-live="polite"></pre><div class="lights" id="l-' + n + '"></div><div class="nfoot"><button class="btn" type="button" data-run="' + n + '">sudo ./scripts/' + n + '.sh</button></div></div>';
  }).join("");
  function nodeHead() { NODES.forEach(function (n) { $("h-" + n).textContent = host(n); $("ip-" + n).textContent = ip(n, "mgmt") + ", " + ROLE[n].toLowerCase(); }); }
  function lights(n) { $("l-" + n).innerHTML = M.SERVICES[n].map(function (sv) { return '<span class="light" data-svc="' + sv[0] + '"><i></i>' + sv[1] + '</span>'; }).join(""); }
  function out(n, cls, text) { var t = $("t-" + n), sp = document.createElement("span"); sp.className = cls; sp.textContent = text + "\n"; t.appendChild(sp); t.scrollTop = t.scrollHeight; }
  function light(n, key, state) { var el = $("l-" + n).querySelector('[data-svc="' + key + '"]'); if (el) { el.classList.remove("on", "err"); if (state) el.classList.add(state); } }
  function setState(n, st, label) {
    installState[n] = st; var card = $("n-" + n); card.classList.toggle("done", st === "done"); card.classList.toggle("fail", st === "fail");
    $("st-" + n).className = "chip" + (st === "done" ? " ok" : st === "fail" ? " bad" : st === "running" ? " warn" : ""); $("st-" + n).textContent = label;
    drawTopo(); updateGlobal();
  }
  function updateGlobal() {
    var any = NODES.some(function (n) { return installState[n] === "running"; }), fail = NODES.some(function (n) { return installState[n] === "fail"; });
    var allDone = NODES.every(function (n) { return installState[n] === "done"; });
    $("discover").disabled = !(installState.controller === "done" && installState.compute === "done") || installState.discovered;
    icon(any ? "run" : fail ? "bad" : installState.discovered && allDone ? "ok" : "idle");
    document.title = any ? "● Installing, OpenStack lab" : installState.discovered && allDone ? "✔ Cloud ready, OpenStack lab" : "OpenStack Three-Node Lab";
    $("install-status").textContent = installState.discovered && allDone ? "Cloud ready: launch a VM below." : fail ? "An agent is waiting for RabbitMQ on the controller." : "";
    renderLaunchCmds();
  }
  function run(n, done) {
    if (installState[n] === "running") return;
    clearTimeout(timers[n]); $("t-" + n).textContent = ""; lights(n);
    var plan = M.steps(v)[n], early = n !== "controller" && installState.controller !== "done", si = 0, li = 0, total = plan.reduce(function (a, s) { return a + s[1].length; }, 0), count = 0;
    setState(n, "running", "running");
    out(n, "h", "$ sudo ./scripts/" + n + ".sh"); out(n, "i", "[INFO] " + ts() + " - Configuration loaded from configs/cluster.env");
    (function tick() {
      if (si >= plan.length) {
        if (early) {
          var agents = n === "neutron" ? ["ovs-agent", "l3-agent", "dhcp-agent", "metadata-agent"] : ["ovs-agent", "nova-compute"];
          out(n, "e", "[ERROR] AMQP server on " + v.IP_CONTROLLER_MGMT + ":5672 is unreachable: [Errno 111] ECONNREFUSED. Trying again in 2 seconds.");
          out(n, "e", "[ERROR] AMQP server on " + v.IP_CONTROLLER_MGMT + ":5672 is unreachable: [Errno 111] ECONNREFUSED. Trying again in 4 seconds.");
          out(n, "w", "# The script finished, but its agents cannot reach RabbitMQ: the controller is not installed yet.");
          agents.forEach(function (a) { light(n, a, "err"); });
          setState(n, "fail", "waiting for controller");
        } else setState(n, "done", "installed");
        if (n === "controller") NODES.forEach(function (m) { if (installState[m] === "fail") recover(m); });
        if (done) done(); return;
      }
      var step = plan[si];
      if (li === 0) out(n, "h", "========== " + step[0] + " ==========");
      var line = step[1][li];
      if (line.indexOf("OK ") === 0) out(n, "s", "[SUCCESS] " + ts() + " - " + line.slice(3));
      else if (line.indexOf("WARN ") === 0) out(n, "w", "[WARN] " + ts() + " - " + line.slice(5));
      else out(n, line.indexOf("  ") === 0 ? "c" : "i", "[INFO] " + ts() + " - " + line);
      li++; count++; $("pg-" + n).style.width = (count / total * 100) + "%";
      if (li >= step[1].length) { step[2].forEach(function (sv) { if (!(early && /agent|nova-compute/.test(sv))) light(n, sv, "on"); }); si++; li = 0; }
      timers[n] = setTimeout(tick, reduced ? 0 : (90 + Math.random() * 160) / speed);
    })();
  }
  function recover(n) {
    out(n, "s", "[INFO] " + ts() + " - Reconnected to AMQP server on " + v.IP_CONTROLLER_MGMT + ":5672 via [amqp] client");
    M.SERVICES[n].forEach(function (sv) { light(n, sv[0], "on"); });
    setState(n, "done", "installed");
  }
  $("nodes").addEventListener("click", function (e) { var b = e.target.closest("[data-run]"); if (b && !runningAll) run(b.dataset.run); });
  $("run-all").addEventListener("click", function () {
    if (runningAll) return; runningAll = true; this.disabled = true;
    var self = this, order = NODES.filter(function (n) { return installState[n] !== "done"; });
    (function next() { var n = order.shift(); if (!n) { runningAll = false; self.disabled = false; if (!installState.discovered) discover(); return; } run(n, next); })();
  });
  function discover() {
    if (installState.controller !== "done" || installState.compute !== "done" || installState.discovered) return;
    var c = "controller", u = function () { return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, function (ch) { var r = Math.random() * 16 | 0; return (ch === "x" ? r : (r & 3 | 8)).toString(16); }); }, cell = u();
    out(c, "h", '$ su -s /bin/sh -c "nova-manage cell_v2 discover_hosts --verbose" nova');
    ["Found 2 cell mappings.", "Skipping cell0 since it does not contain hosts.", "Getting computes from cell 'cell1': " + cell, "Checking host mapping for compute host '" + v.HOST_COMPUTE + "': " + u(), "Creating host mapping for compute host '" + v.HOST_COMPUTE + "': " + u(), "Found 1 unmapped computes in cell: " + cell].forEach(function (l) { out(c, "c", l); });
    installState.discovered = true; updateGlobal(); drawTopo();
  }
  $("discover").addEventListener("click", discover);
  $("speed").addEventListener("click", function (e) { var b = e.target.closest("button"); if (!b) return; speed = +b.dataset.s; this.querySelectorAll("button").forEach(function (x) { x.setAttribute("aria-pressed", String(x === b)); }); });
  $("reset-install").addEventListener("click", function () {
    if (runningAll) return;
    NODES.forEach(function (n) { clearTimeout(timers[n]); $("t-" + n).textContent = ""; $("pg-" + n).style.width = "0"; lights(n); installState[n] = "idle"; setState(n, "idle", "not installed"); });
    installState.discovered = false; L.done = 0; $("lterm").textContent = ""; litHops = 0; updateGlobal(); drawPath(); $("hop-info").textContent = "Run the commands to build the network, then send a ping.";
  });

  /* ---------- launch a VM ---------- */
  var L = { done: 0 }, litHops = 0, selHop = -1;
  function provider() {
    var c = M.cidr(v.PROVIDER_NETWORK) || M.cidr("192.168.116.0/24"), n2ip = function (n) { return [n >>> 24, n >>> 16 & 255, n >>> 8 & 255, n & 255].join("."); };
    return { cidr: n2ip(c.net) + "/" + c.bits, gw: n2ip(c.net + 1), start: n2ip(c.net + 200), end: n2ip(c.net + 250), fip: n2ip(c.net + 217) };
  }
  function table(rows) {
    var w = [0, 0]; rows.forEach(function (r) { w[0] = Math.max(w[0], r[0].length); w[1] = Math.max(w[1], String(r[1]).length); });
    var line = "+" + "-".repeat(w[0] + 2) + "+" + "-".repeat(w[1] + 2) + "+";
    return [line, "| " + "Field".padEnd(w[0]) + " | " + "Value".padEnd(w[1]) + " |", line].concat(rows.map(function (r) { return "| " + r[0].padEnd(w[0]) + " | " + String(r[1]).padEnd(w[1]) + " |"; }), [line]).join("\n");
  }
  function CMDS() {
    var p = provider(), id = function (k) { return ("4f" + k + "c2a9e1b7d3").slice(0, 8) + "-" + "9a1e-4c1b-8f2d-" + ("6b4e2a" + k + "17c0d55").slice(0, 12); };
    return [
      { t: "External network", c: "openstack network create --external --provider-network-type flat \\\n  --provider-physical-network physnet1 external", o: function () { return table([["id", id(1)], ["name", "external"], ["provider:network_type", "flat"], ["provider:physical_network", "physnet1"], ["router:external", "External"], ["status", "ACTIVE"]]); } },
      { t: "External subnet", c: "openstack subnet create --network external \\\n  --subnet-range " + p.cidr + " \\\n  --allocation-pool start=" + p.start + ",end=" + p.end + " \\\n  --gateway " + p.gw + " --dns-nameserver 8.8.8.8 external-subnet", o: function () { return table([["allocation_pools", p.start + "-" + p.end], ["cidr", p.cidr], ["gateway_ip", p.gw], ["name", "external-subnet"]]); } },
      { t: "Internal network", c: "openstack network create internal", o: function () { return table([["id", id(3)], ["name", "internal"], ["provider:network_type", "vxlan"], ["provider:segmentation_id", "64"], ["status", "ACTIVE"]]); } },
      { t: "Internal subnet", c: "openstack subnet create --network internal \\\n  --subnet-range 10.0.0.0/24 --gateway 10.0.0.1 \\\n  --dns-nameserver 8.8.8.8 internal-subnet", o: function () { return table([["cidr", "10.0.0.0/24"], ["gateway_ip", "10.0.0.1"], ["name", "internal-subnet"]]); } },
      { t: "Router", c: "openstack router create router1\nopenstack router set --external-gateway external router1\nopenstack router add subnet router1 internal-subnet", o: function () { return table([["name", "router1"], ["external_gateway_info", "network external, ip " + p.start], ["status", "ACTIVE"]]); } },
      { t: "Allow ping and SSH", c: "openstack security group rule create --proto icmp default\nopenstack security group rule create --proto tcp --dst-port 22 default", o: function () { return table([["direction", "ingress"], ["protocol", "icmp, tcp/22"], ["remote_ip_prefix", "0.0.0.0/0"]]); } },
      { t: "Keypair and flavor", c: "openstack keypair create mykey > mykey.pem && chmod 600 mykey.pem\nopenstack flavor create --ram 512 --disk 1 --vcpus 1 m1.tiny", o: function () { return table([["name", "m1.tiny"], ["ram", "512"], ["disk", "1"], ["vcpus", "1"]]); } },
      { t: "Launch the VM", c: "openstack server create --flavor m1.tiny --image cirros \\\n  --network internal --key-name mykey testvm", vm: true, o: function () { return installState.discovered ? table([["name", "testvm"], ["status", "ACTIVE"], ["addresses", "internal=10.0.0.23"], ["OS-EXT-SRV-ATTR:host", v.HOST_COMPUTE], ["image", "cirros (0.4.0)"]]) : null; } },
      { t: "Floating IP", c: "openstack floating ip create external\nopenstack server add floating ip testvm " + p.fip, o: function () { return table([["floating_ip_address", p.fip], ["fixed_ip_address", "10.0.0.23"], ["router_id", "router1"], ["status", "ACTIVE"]]); } },
      { t: "Ping it", c: "ping -c 3 " + p.fip, ping: true, o: function () { return ["PING " + p.fip + " (" + p.fip + ") 56(84) bytes of data.", "64 bytes from " + p.fip + ": icmp_seq=1 ttl=63 time=2.41 ms", "64 bytes from " + p.fip + ": icmp_seq=2 ttl=63 time=1.12 ms", "64 bytes from " + p.fip + ": icmp_seq=3 ttl=63 time=1.07 ms", "", "--- " + p.fip + " ping statistics ---", "3 packets transmitted, 3 received, 0% packet loss"].join("\n"); } }
    ];
  }
  function renderLaunchCmds() {
    var list = CMDS();
    $("cmds").innerHTML = list.map(function (c, i) { return '<button type="button" data-i="' + i + '" class="' + (i < L.done ? "done" : i === L.done ? "next" : "") + '"' + (i > L.done ? " disabled" : "") + '><i>' + (i < L.done ? "✓" : i + 1) + '</i><span>' + c.t + '</span></button>'; }).join("") + '<button type="button" class="btn small" id="l-reset" style="margin-top:6px;justify-content:center;display:flex">Start over</button>';
  }
  function lout(cls, text) { var t = $("lterm"), sp = document.createElement("span"); sp.className = cls; sp.textContent = text + "\n"; t.appendChild(sp); t.scrollTop = t.scrollHeight; }
  $("cmds").addEventListener("click", function (e) {
    if (e.target.closest("#l-reset")) { L.done = 0; $("lterm").textContent = ""; litHops = 0; selHop = -1; drawPath(); renderLaunchCmds(); $("hop-info").textContent = "Run the commands to build the network, then send a ping."; return; }
    var b = e.target.closest("button[data-i]"); if (!b) return;
    var i = +b.dataset.i, c = CMDS()[i];
    lout("h", "$ " + c.c.replace(/\n/g, "\n$ ").replace(/\\\n\$ /g, "\\\n  "));
    if (installState.controller !== "done") { lout("e", "Failed to discover available identity versions when contacting http://" + v.IP_CONTROLLER_PUBLIC + ":5000/v3. Attempting to parse version from URL."); lout("e", "Unable to establish connection to http://" + v.IP_CONTROLLER_PUBLIC + ":5000/v3/auth/tokens: Connection refused"); lout("w", "# Install the controller first (section 02)."); return; }
    if (i <= 6 && installState.neutron !== "done" && i === 4) { lout("w", "# The router is created, but no L3 agent is alive to host it until the network node is installed."); }
    var res = c.o();
    if (c.vm && !res) { lout("c", table([["name", "testvm"], ["status", "ERROR"], ["fault", "No valid host was found. There are not enough hosts available."]])); lout("w", "# Install the compute node and run discover_hosts (section 02), then try again."); return; }
    lout("c", res);
    L.done = Math.max(L.done, i + 1); renderLaunchCmds();
    if (c.ping) animatePing(); else { litHops = 0; drawPath(); }
  });

  var HOPS = function () {
    var p = provider();
    return [
      { n: "testvm", s: "10.0.0.23 on " + v.HOST_COMPUTE, cfg: "openstack server create ... --network internal", why: "The VM's virtual NIC is a tap device that libvirt plugs into the host." },
      { n: "qbr + iptables", s: "security groups", cfg: "[securitygroup]\nfirewall_driver = iptables_hybrid", why: "The hybrid firewall puts a Linux bridge between the tap and OVS so iptables can apply the ICMP and SSH rules you added." },
      { n: "br-int", s: v.HOST_COMPUTE, cfg: "[ovs]\nlocal_ip = " + v.IP_COMPUTE_MGMT, why: "The integration bridge tags the packet with the internal network's local VLAN and hands it to the tunnel bridge." },
      { n: "VXLAN", s: v.IP_COMPUTE_MGMT + " → " + v.IP_NEUTRON_MGMT, cfg: "[agent]\ntunnel_types = vxlan\nl2_population = True\n\n[ml2_type_vxlan]\nvni_ranges = 1:1000", why: "The frame is wrapped in UDP port 4789 and sent across the management network to the network node." },
      { n: "br-int", s: v.HOST_NEUTRON, cfg: "[ovs]\nlocal_ip = " + v.IP_NEUTRON_MGMT, why: "The network node unwraps it and delivers it to the router's internal port, 10.0.0.1." },
      { n: "qrouter", s: "NAT 10.0.0.23 ↔ " + p.fip, cfg: "[DEFAULT]\ninterface_driver = openvswitch\nexternal_network_bridge = br-ex", why: "The L3 agent's router namespace rewrites the source address to the floating IP. This is where ping replies turn back around." },
      { n: "br-ex", s: "physnet1", cfg: "bridge_mappings = physnet1:br-ex\nflat_networks = physnet1", why: "physnet1, the external network's physical network, is mapped onto br-ex." },
      { n: v.IFACE_NEUTRON_PUBLIC, s: v.IP_NEUTRON_PUBLIC, cfg: "ovs-vsctl add-port br-ex " + v.IFACE_NEUTRON_PUBLIC, why: "neutron.sh moves the provider NIC into br-ex, which is why it warns that networking may need reconfiguring." },
      { n: "you", s: p.cidr, cfg: "ping " + p.fip, why: "Any machine on the provider network can now reach the VM at its floating IP." }
    ];
  };
  function drawPath() {
    var hops = HOPS(), W = 1000, H = 150, n = hops.length, gap = W / n;
    var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" role="img" aria-label="Packet path from the VM to the provider network">';
    s += '<line x1="' + gap / 2 + '" x2="' + (W - gap / 2) + '" y1="58" y2="58" stroke="var(--line)" stroke-width="3"/>';
    s += '<text x="' + gap * 1.5 + '" y="128" text-anchor="middle" font-size="12" font-family="var(--mono)" fill="var(--ink-3)">compute node</text><text x="' + gap * 3.5 + '" y="128" text-anchor="middle" font-size="12" font-family="var(--mono)" fill="var(--vx)">tunnel</text><text x="' + gap * 6 + '" y="128" text-anchor="middle" font-size="12" font-family="var(--mono)" fill="var(--ink-3)">network node</text>';
    hops.forEach(function (h, i) {
      var cx = gap * i + gap / 2, w = gap - 12;
      s += '<g class="hop' + (i < litHops ? " lit" : "") + (i === selHop ? " sel" : "") + '" data-h="' + i + '" tabindex="0" role="button" aria-label="' + esc(h.n) + '"><rect x="' + (cx - w / 2) + '" y="28" width="' + w + '" height="60" rx="10" fill="var(--surface-2)" stroke="' + (i === 3 ? "var(--vx)" : i >= 6 ? "var(--prov)" : "var(--line)") + '" stroke-width="1.5"/>';
      s += '<text x="' + cx + '" y="54" text-anchor="middle" font-size="13" font-weight="700" fill="var(--ink)">' + esc(h.n) + '</text><text x="' + cx + '" y="72" text-anchor="middle" font-size="9.5" font-family="var(--mono)" fill="var(--ink-3)">' + esc(h.s.length > 17 ? h.s.slice(0, 16) + "…" : h.s) + '</text></g>';
    });
    s += '<circle id="pkt" r="7" cx="' + (gap * Math.max(litHops - 1, 0) + gap / 2) + '" cy="20" fill="var(--ok)" opacity="' + (litHops ? 1 : 0) + '"/>';
    $("path").innerHTML = s + "</svg>";
  }
  function showHop(i) { selHop = i; var h = HOPS()[i]; $("hop-info").innerHTML = "<b>" + esc(h.n) + "</b>, " + esc(h.s) + ". " + esc(h.why) + "<pre>" + esc(h.cfg) + "</pre>"; drawPath(); }
  $("path").addEventListener("click", function (e) { var g = e.target.closest(".hop"); if (g) showHop(+g.dataset.h); });
  $("path").addEventListener("keydown", function (e) { var g = e.target.closest(".hop"); if (g && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); showHop(+g.dataset.h); } });
  function animatePing() {
    var n = HOPS().length, i = 0; litHops = 0; drawPath();
    (function step() { litHops = ++i; drawPath(); var pkt = $("pkt"), gap = 1000 / n; pkt.setAttribute("cx", gap * (i - 1) + gap / 2); var pe = $("path"); if (pe.scrollWidth > pe.clientWidth) pe.scrollLeft = (gap * (i - 1) + gap / 2) * pe.scrollWidth / 1000 - pe.clientWidth / 2; if (i < n) setTimeout(step, reduced ? 0 : 260); else showHop(5); })();
  }

  /* ---------- ports and firewall ---------- */
  var PORTS = [["MariaDB", 3306, "tcp", "controller", "mgmt"], ["RabbitMQ", 5672, "tcp", "controller", "mgmt"], ["Memcached", 11211, "tcp", "controller", "mgmt"], ["Keystone", 5000, "tcp", "controller", "both"], ["Glance", 9292, "tcp", "controller", "both"], ["Nova API", 8774, "tcp", "controller", "both"], ["Nova metadata", 8775, "tcp", "controller", "mgmt"], ["Placement", 8778, "tcp", "controller", "both"], ["Neutron server", 9696, "tcp", "controller", "both"], ["noVNC proxy", 6080, "tcp", "controller", "prov"], ["Horizon", 80, "tcp", "controller", "prov"], ["VXLAN", 4789, "udp", "neutron", "mgmt"], ["VXLAN", 4789, "udp", "compute", "mgmt"], ["VNC consoles", "5900:5999", "tcp", "compute", "mgmt"], ["libvirt (TCP, no auth)", 16509, "tcp", "compute", "mgmt"]];
  var fwNode = "controller";
  $("fw-seg").innerHTML = NODES.map(function (n) { return '<button type="button" data-n="' + n + '" aria-pressed="' + (n === fwNode) + '">' + n + '</button>'; }).join("");
  $("fw-seg").addEventListener("click", function (e) { var b = e.target.closest("button"); if (!b) return; fwNode = b.dataset.n; this.querySelectorAll("button").forEach(function (x) { x.setAttribute("aria-pressed", String(x === b)); }); renderPorts(); });
  function renderPorts() {
    $("ptable").innerHTML = '<table class="ptable"><thead><tr><th>Service</th><th>Port</th><th>Node</th><th>Reached from</th></tr></thead><tbody>' + PORTS.map(function (p) { return '<tr class="' + (p[3] === fwNode ? "sel" : "") + '" data-n="' + p[3] + '"><td>' + p[0] + '</td><td class="n">' + p[1] + "/" + p[2] + '</td><td class="n">' + esc(host(p[3])) + '</td><td>' + (p[4] === "mgmt" ? '<span class="chip mgmt">management</span>' : p[4] === "prov" ? '<span class="chip prov">provider</span>' : '<span class="chip mgmt">mgmt</span> <span class="chip prov">provider</span>') + '</td></tr>'; }).join("") + "</tbody></table>";
    $("fw-node").textContent = host(fwNode);
    var lines = ["sudo ufw default deny incoming", "sudo ufw default allow outgoing", "sudo ufw allow 22/tcp"];
    PORTS.filter(function (p) { return p[3] === fwNode; }).forEach(function (p) {
      var port = String(p[1]);
      if (p[4] === "mgmt" || p[4] === "both") lines.push("sudo ufw allow from " + v.MGMT_NETWORK + " to any port " + port + " proto " + p[2] + "   # " + p[0]);
      if (p[4] === "prov" || p[4] === "both") lines.push("sudo ufw allow from " + v.PROVIDER_NETWORK + " to any port " + port + " proto " + p[2] + "   # " + p[0]);
    });
    lines.push("sudo ufw enable");
    $("fw").textContent = lines.join("\n");
  }
  $("ptable").addEventListener("click", function (e) { var tr = e.target.closest("tr[data-n]"); if (!tr) return; fwNode = tr.dataset.n; document.querySelectorAll("#fw-seg button").forEach(function (x) { x.setAttribute("aria-pressed", String(x.dataset.n === fwNode)); }); renderPorts(); });

  /* ---------- doctor ---------- */
  var dx = 0;
  function DX() {
    var c = v.IP_CONTROLLER_MGMT;
    return [
      ["Database connection errors", [["Is MariaDB listening?", "On " + v.HOST_CONTROLLER + ":", "ss -tlnp | grep 3306"], ["Check the bind address", "The scripts write 0.0.0.0, so every interface listens.", "grep bind-address /etc/mysql/mariadb.conf.d/99-openstack.cnf"], ["Reach it from another node", "", "mysql -h " + c + " -u root -e \"SELECT 1;\""]]],
      ["RabbitMQ connection failures", [["Is RabbitMQ up?", "On " + v.HOST_CONTROLLER + ":", "rabbitmqctl status"], ["Does the openstack user exist?", "", "rabbitmqctl list_users\nrabbitmqctl list_permissions"], ["Test from compute or network", "", "python3 -c \"import pika; pika.BlockingConnection(pika.ConnectionParameters('" + c + "'))\""]]],
      ["Network agent not listed", [["Check the agent on that node", "", "systemctl status neutron-openvswitch-agent\njournalctl -u neutron-openvswitch-agent -f"], ["Check the tunnel address", "local_ip must be this node's management address.", "grep local_ip /etc/neutron/plugins/ml2/openvswitch_agent.ini"], ["List agents from the controller", "", "source /root/admin-openrc\nopenstack network agent list"]]],
      ["Compute host not discovered", [["Is nova-compute running?", "On " + v.HOST_COMPUTE + ":", "systemctl status nova-compute\njournalctl -u nova-compute -f"], ["Map the host into a cell", "On " + v.HOST_CONTROLLER + ":", "su -s /bin/sh -c \"nova-manage cell_v2 discover_hosts --verbose\" nova"], ["Confirm", "", "nova-manage cell_v2 list_cells\nopenstack hypervisor list"]]],
      ["VNC console not opening", [["Is the proxy running?", "On " + v.HOST_CONTROLLER + ":", "systemctl status nova-novncproxy"], ["Check the base URL on compute", "It must be an address your browser can reach: http://" + v.IP_CONTROLLER_PUBLIC + ":6080.", "grep -A5 \"\\[vnc\\]\" /etc/nova/nova.conf"]]],
      ["VM gets no IP or metadata", [["Check DHCP and metadata agents", "On " + v.HOST_NEUTRON + ":", "systemctl status neutron-dhcp-agent neutron-metadata-agent"], ["Look at the bridges", "", "ovs-vsctl show"], ["Look for the namespaces", "qdhcp- and qrouter- namespaces should exist.", "ip netns list"]]],
      ["Firewall blocking traffic", [["Check ufw", "", "ufw status"], ["Open the right ports", "Use the generator in section 04 for each node.", "ufw allow from " + v.MGMT_NETWORK + " to any port 4789 proto udp"]]],
      ["Wrong interface or IP", [["Compare addresses", "The IP on the management NIC must equal local_ip.", "ip addr show " + v.IFACE_COMPUTE_MGMT], ["Check the agent config", "", "cat /etc/neutron/plugins/ml2/openvswitch_agent.ini"], ["Ping between tunnel endpoints", "", "ping -c 3 " + v.IP_NEUTRON_MGMT]]]
    ];
  }
  function renderDoctor() {
    var list = DX();
    $("symptoms").innerHTML = list.map(function (d, i) { return '<button type="button" data-i="' + i + '" aria-pressed="' + (i === dx) + '">' + d[0] + '</button>'; }).join("");
    $("dx-title").textContent = list[dx][0];
    $("checks").innerHTML = list[dx][1].map(function (c) { return '<li><b>' + esc(c[0]) + '</b>' + (c[1] ? '<p>' + esc(c[1]) + '</p>' : "") + '<div class="cmd"><pre>' + esc(c[2]) + '</pre><button class="copy" type="button">Copy</button></div></li>'; }).join("");
  }
  $("symptoms").addEventListener("click", function (e) { var b = e.target.closest("button"); if (b) { dx = +b.dataset.i; renderDoctor(); } });

  /* ---------- notes ---------- */
  var NOTES = [
    ["bad", "Security", "libvirt accepts anyone on the network", "libvirtd.conf sets listen_tcp = 1 and auth_tcp = \"none\" for live migration. Anyone who can reach port 16509 on the compute node can start, stop or read every VM."],
    ["bad", "Time", "The controller never gets time sync", "neutron.sh and compute.sh install NTP; controller.sh does not, and none of them point at a shared server. Keystone tokens and RabbitMQ heartbeats suffer when clocks drift apart."],
    ["warn", "Config", "Two settings do nothing", "USE_SINGLE_NIC and NETWORK_CONFIG_METHOD appear in cluster.env, but no script reads them. A single-NIC lab still gets its only interface moved into br-ex."],
    ["warn", "Network", "Moving the NIC into br-ex", "neutron.sh adds the provider interface to br-ex but never moves its IP address to the bridge, so the network node loses its provider address until you fix netplan by hand."],
    ["warn", "Hosts", "Hostnames point at the provider side", "/etc/hosts maps every hostname to its provider IP, while services talk over management IPs. Anything that resolves a hostname, like live migration, takes the other network."],
    ["warn", "Secrets", "Default passwords everywhere", "admin_pass, rabbit, service_pass and the database passwords ship as defaults, MariaDB binds to 0.0.0.0, and every endpoint is plain HTTP. The configurator above flags the defaults."],
    ["", "Docs", "Names that do not exist", "The README copies an openstack-yoga-3node folder (the repository is Openstack-Setup-3-nodes), and a missing-config error points to a cluster.env.example that is not in the repository."],
    ["", "Config", "Unused tunnel and GRE settings", "ML2 enables GRE with an ID range, but only VXLAN is used. The three TUNNEL_IP_* values are never read either: the scripts take the management IPs directly."],
    ["", "Ubuntu", "The Yoga archive on 22.04", "Ubuntu 22.04 ships Yoga itself; cloud-archive:yoga is for 20.04. The scripts ignore the error, so it works, but the warning in the log is expected."]
  ];
  $("notes-list").innerHTML = NOTES.map(function (n) { return '<div class="card"><span class="chip ' + n[0] + '">' + n[1] + '</span><h3>' + n[2] + '</h3><p>' + esc(n[3]) + '</p></div>'; }).join("");

  document.addEventListener("click", function (e) {
    var b = e.target.closest(".copy"); if (!b) return;
    var t = b.previousElementSibling.textContent;
    (navigator.clipboard ? navigator.clipboard.writeText(t) : Promise.reject()).then(function () { b.textContent = "Copied"; }, function () { b.textContent = "Select it"; });
    setTimeout(function () { b.textContent = "Copy"; }, 1400);
  });

  drawTopo(); refreshForm(); renderPreview(); nodeHead(); NODES.forEach(lights); updateGlobal(); renderPorts(); renderDoctor(); drawPath();
  $("form").addEventListener("input", nodeHead);
})();
