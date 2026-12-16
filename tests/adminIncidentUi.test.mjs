// MP3-5e : verification du raccordement des ecrans d'incidents (sans navigateur).
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
const read = (p) => fs.readFileSync(new URL("../" + p, import.meta.url), "utf8");
const crm = read("components/AdminCrm.js"), home = read("components/AdminHome.js"), counters = read("lib/adminCounters.js"), admin = read("pages/admin.js");
test("CRM : panneau, badge, filtre et chargement", () => {
  assert.match(crm, /function IncidentPanel\(\{ order, incident, onDone \}\)/);
  assert.match(crm, /<IncidentPanel order=\{o\} incident=\{openIncidentFor\(o\.id, incidents\)\}/);
  assert.match(crm, /data-testid="orders-incident-badge"/);
  assert.match(crm, /statusFilter === "incident" && !openIncidentFor\(o\.id, incidents\)/);
  assert.match(crm, /supabase\.rpc\("admin_payment_incidents", \{ p_status: null \}\)/);
  assert.match(crm, /!\(openIncidentFor\(o\.id, incidents\) && o\.status === "pending_transfer"\) && <TransferPanel/);
  for (const rpc of ["admin_open_payment_incident", "admin_resolve_incident_refund", "admin_resolve_incident_confirm"]) assert.ok(crm.includes('"' + rpc + '"'), rpc);
});
test("Accueil et menu", () => {
  assert.match(home, /key: "incidents",[\s\S]*goOrders\("incident"\)/);
  assert.match(admin, /counters\.orders\.incidents > 0/);
  assert.match(counters, /menu: alerts\.length \+ toShip \+ incidentsOpen/);
  assert.match(counters, /urgent: ordersOut\.alert > 0 \|\| ordersOut\.incidents > 0/);
});
test("compteur d'incidents : resultat, SQL absent, panne", async () => {
  const src = counters.replace(/\r\n/g, "\n");
  const body = src.slice(src.indexOf("async function loadOpenIncidentCount"), src.indexOf("export async function loadAdminCounters"));
  const make = (res) => new Function("supabase", body + "\nreturn loadOpenIncidentCount;")({ rpc: async () => { if (res instanceof Error) throw res; return res; } });
  let failed = [];
  assert.equal(await make({ data: [{ id: 1 }, { id: 2 }], error: null })(failed), 2); assert.deepEqual(failed, []);
  assert.equal(await make({ data: null, error: { code: "PGRST202", message: "Could not find the function" } })(failed), 0); assert.deepEqual(failed, []);
  assert.equal(await make({ data: null, error: { code: "42501", message: "permission denied" } })(failed), 0); assert.deepEqual(failed, ["incidents"]);
  failed = []; assert.equal(await make(new Error("network"))(failed), 0); assert.deepEqual(failed, ["incidents"]);
});
