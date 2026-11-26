// Growth Center API: data endpoints + AI Growth Analyst (Gemini function calling)
import { createClient } from "npm:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
let GEMINI_KEY = Deno.env.get("GEMINI_API_KEY") ?? "";
async function geminiKey() {
  if (!GEMINI_KEY) { const { data } = await db.rpc("get_app_secret", { n: "GEMINI_API_KEY" }); GEMINI_KEY = data ?? ""; }
  return GEMINI_KEY;
}
let MODELS: string[] = [];
async function models() {
  if (!MODELS.length) {
    const { data } = await db.rpc("get_app_secret", { n: "GEMINI_MODELS" });
    MODELS = String(data || "gemini-3-flash-preview,gemini-3.8-flash,gemini-3.5-flash,gemini-3.5-flash-lite").split(",").map((s) => s.trim()).filter(Boolean);
  }
  return MODELS;
}
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET,POST,PATCH,DELETE,OPTIONS",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const STAGES = ["prospecting", "contacted", "proposal_sent", "negotiating", "partner_confirmed", "lost", "withdrawn"];

async function must<T>(p: PromiseLike<{ data: T; error: unknown }>): Promise<T> {
  const { data, error } = await p;
  if (error) throw new Error((error as { message?: string }).message ?? String(error));
  return data;
}
const log = (entity: string, entity_id: string, change: string, via = "app") => db.from("change_log").insert({ entity, entity_id, change, via });

// ---------- data actions (shared by REST + chatbot confirmation) ----------
async function updateOpportunity(id: string, b: Record<string, unknown>, via = "app") {
  const cur = await must(db.from("v_opportunities_current").select("*").eq("opportunity_id", id).maybeSingle());
  if (!cur) throw new Error("Opportunity not found");
  const stage = (b.stage as string) ?? cur.stage;
  if (!STAGES.includes(stage)) throw new Error("Invalid stage");
  const proposed = b.proposed_value_inr != null ? Number(b.proposed_value_inr) : cur.proposed_value_inr;
  let confirmed = b.confirmed_value_inr != null ? Number(b.confirmed_value_inr) : cur.confirmed_value_inr;
  if (stage !== "partner_confirmed") confirmed = 0;
  else if (!confirmed) confirmed = proposed;
  const row = {
    history_id: "OH-APP-" + crypto.randomUUID().slice(0, 8), opportunity_id: id, opportunity_name: cur.opportunity_name,
    brand_id: cur.brand_id, brand_name: cur.brand_name, stage, proposed_value_inr: proposed, confirmed_value_inr: confirmed,
    owner_name: (b.owner_name as string) ?? cur.owner_name, effective_at: new Date().toISOString(), changed_via: via,
  };
  await must(db.from("opportunity_history").insert(row));
  await log("opportunity", id, `${cur.stage} -> ${stage}, proposed ${proposed}, confirmed ${confirmed}`, via);
  return row;
}
async function createTask(b: Record<string, unknown>, via = "app") {
  const allowed = ["title", "owner_name", "due_date", "status", "priority", "sponsor_campaign_id", "opportunity_id", "initiative_id", "notes"];
  const row: Record<string, unknown> = { source: via };
  for (const k of allowed) if (b[k] !== undefined && b[k] !== "") row[k] = b[k];
  if (!row.title) throw new Error("title required");
  const t = await must(db.from("tasks").insert(row).select().single());
  await log("task", String(t.task_id), "created: " + row.title, via);
  return t;
}
async function updateCampaign(id: string, b: Record<string, unknown>, via = "app") {
  const allowed = ["campaign_name", "budget_inr", "status", "decision", "decision_note", "owner_name", "objective", "audience"];
  const row: Record<string, unknown> = { updated_at: new Date().toISOString() };
  for (const k of allowed) if (b[k] !== undefined) row[k] = b[k];
  const c = await must(db.from("sponsor_campaigns").update(row).eq("sponsor_campaign_id", id).select().single());
  await log("campaign", id, JSON.stringify(row), via);
  return c;
}

// ---------- AI Growth Analyst ----------
const SYSTEM = `You are the AI Growth Analyst inside the "Sponsorship Growth Center" for a college fest sponsorship team (Challenge B: maximise sponsorship cash before the fest).
You answer ONLY from the app's live database via your tools. Never use outside/generic knowledge for numbers. Today is ${new Date().toISOString().slice(0, 10)}.

DATA (PostgreSQL, read with run_sql; all money INR):
- event_info: CampusFest 2025 (fictional), 12-13 Apr 2025, history 15 Jan-20 Apr 2025.
- targets(effective_at, qualified_brands_goal, confirmed_partnerships_goal, target_version, confirmed_value_goal_inr [SIMULATED by the team, not source data]). Use the latest version <= the date asked.
- brands(brand_id, brand_name, industry, owner_name, created_at); sponsor_contacts(contact_id, contact_name, job_title, brand_id)
- sponsor_campaigns(sponsor_campaign_id SC01.., campaign_name, channel, owner_name, budget_inr [SIMULATED planning budget, not actual spend], status, decision, decision_note)
- sponsor_interactions(interaction_id, attempt_id, origin_interaction_id, brand_id, contact_id, sponsor_campaign_id, event_type [outreach_sent, delivered, replied, meeting_booked, meeting_held, opt_out, introduction_received, web_inbound], outcome [sent, delivered, positive, neutral, not_interested, wrong_contact, scheduled, attended, do_not_contact, introduced, interest_submitted], occurred_at). Already de-duplicated. Repeat outreach to the same brand is not a new brand: count distinct brand_id for brand funnels, distinct attempt_id for attempts.
- brand_qualification(history_id, brand_id, qualification_status [unreviewed, engaged, qualified, unqualified, dormant], reason, sponsor_campaign_id, effective_at): FULL-STATE HISTORY. Never count raw rows; use qual_state(cutoff) or view v_brand_qualification_current.
- partner_opportunities(opportunity_id, brand_id, sponsor_campaign_id = originating campaign, originating_campaign_name, support_type cash|in_kind, created_at)
- opportunity_history(history_id, opportunity_id, stage [prospecting, contacted, proposal_sent, negotiating, partner_confirmed, lost, withdrawn], proposed_value_inr, confirmed_value_inr, owner_name, effective_at, changed_via): FULL-STATE HISTORY. Use opp_state(cutoff) or view v_opportunities_current (latest version per opportunity, incl. sponsor_campaign_id, originating_campaign_name, support_type).
- sponsor_activations: sponsor-to-attendee-campaign links; association only, NOT causal uplift.
- stage_probability(stage, win_probability, basis): historical stage->confirmed rates used for weighted pipeline.
- initiatives(initiative_id I1-I5, rank, name, budget_inr, spent_inr, target_signed_inr, target_deals, leading_kpi, scale_rule, change_rule, stop_rule, status, decision, linked_campaign_id): the team's 5-bet growth plan.
- tasks(task_id, title, owner_name, due_date, status todo|in_progress|blocked|done, priority, sponsor_campaign_id, opportunity_id, initiative_id, notes, source)
- change_log(entity, entity_id, change, at, via)
Helpers: opp_state(ts), qual_state(ts), campaign_metrics(ts) -> per-campaign funnel/win rate/recommendation, as_of_cutoff(date) -> end of that day IST, dashboard(date) -> full KPI json (null = latest).
For "as of <date>" questions pass as_of_cutoff('YYYY-MM-DD') to the helpers and filter occurred_at <= cutoff.

RULES:
1. Always call a tool before stating any number. Do arithmetic in SQL (or show the formula) - never guess.
2. Show key figures and say where they come from (table/metric). Separate EVIDENCE (source data) from ASSUMPTIONS (simulated budgets, value goals, stage probabilities, plan targets).
3. Be honest about limits. The data has NO bank receipts/cash-collected records (confirmed_value is a reported amount, not cash received), NO actual spend per campaign (budgets are simulated plans), NO causal attribution (campaign association is observational; activations are not uplift), NO data on sponsors' reasons or real-world brands. If a question needs missing data, say clearly "the data cannot answer this" and what data would be needed. Small samples (n<10) must be flagged.
4. Positive reply != qualified != confirmed partnership. Keep populations separate.
5. Recommendations: name the action (scale / keep / change / stop), the metric that supports it, and the threshold. Prefer initiatives' scale/change/stop rules when relevant.
6. Execution: when the user asks for a task or change (or agrees to your recommendation), YOU must call propose_task / propose_campaign_decision / propose_opportunity_update yourself (never tell the user to do it). These create a PROPOSAL card the user confirms in the UI - say so. Never claim the change is saved. Resolve relative dates (e.g. "next Friday") from today's date.
7. Be concise: short paragraphs or bullets, plain language, INR with lakh formatting where helpful (1 lakh = 100,000).
8. The 2025 fest ended on 13 Apr 2025, so opportunities still open in the data are stale. Say so when projecting. When you cite confirmed_value_goal_inr, say it is a simulated goal.
9. Be efficient: start with get_dashboard when it covers the question; use at most 4 SQL queries per answer.`;

const TOOLS = [{
  functionDeclarations: [
    { name: "get_dashboard", description: "Full KPI snapshot AS OF the given date: kpis (e.g. kpis.confirmed_partnerships is the exact count at end of that day), target version in force, stage breakdown, per-campaign metrics with rule-based recommendation, owners, industries, weekly trend, task counts.", parameters: { type: "OBJECT", properties: { as_of: { type: "STRING", description: "YYYY-MM-DD snapshot date (end of day IST). Omit for latest data." } } } },
    { name: "run_sql", description: "Run ONE read-only PostgreSQL SELECT/WITH query against the app database (max 300 rows returned). Use for any detail, comparison or calculation.", parameters: { type: "OBJECT", properties: { query: { type: "STRING" } }, required: ["query"] } },
    { name: "propose_task", description: "Propose a new task for the management tool. Requires user confirmation in the UI before it is saved.", parameters: { type: "OBJECT", properties: { title: { type: "STRING" }, owner_name: { type: "STRING" }, due_date: { type: "STRING", description: "YYYY-MM-DD" }, priority: { type: "STRING", enum: ["low", "medium", "high"] }, sponsor_campaign_id: { type: "STRING" }, opportunity_id: { type: "STRING" }, initiative_id: { type: "STRING" }, notes: { type: "STRING", description: "include the data evidence behind the task" } }, required: ["title"] } },
    { name: "propose_campaign_decision", description: "Propose setting a campaign's decision (scale/keep/change/stop) with a note. Requires user confirmation.", parameters: { type: "OBJECT", properties: { sponsor_campaign_id: { type: "STRING" }, decision: { type: "STRING", enum: ["scale", "keep", "change", "stop"] }, decision_note: { type: "STRING" } }, required: ["sponsor_campaign_id", "decision", "decision_note"] } },
    { name: "propose_opportunity_update", description: "Propose changing an opportunity's stage or value. Requires user confirmation.", parameters: { type: "OBJECT", properties: { opportunity_id: { type: "STRING" }, stage: { type: "STRING", enum: STAGES }, proposed_value_inr: { type: "NUMBER" }, reason: { type: "STRING" } }, required: ["opportunity_id", "reason"] } },
  ],
}];

async function runTool(name: string, args: Record<string, unknown>, actions: unknown[]) {
  try {
    if (name === "get_dashboard") return await must(db.rpc("dashboard", { as_of: (args.as_of as string) || null }));
    if (name === "run_sql") {
      const { data, error } = await db.rpc("run_readonly_sql", { q: String(args.query) });
      return error ? { error: error.message } : { rows: data };
    }
    if (name.startsWith("propose_")) {
      const type = name.replace("propose_", "");
      const key = type + JSON.stringify(args);
      if (!actions.some((a: any) => a.type + JSON.stringify(a.payload) === key)) actions.push({ type, payload: args });
      return { status: "proposal shown to user; NOT saved until they click Confirm" };
    }
    return { error: "unknown tool" };
  } catch (e) { return { error: String((e as Error).message ?? e) }; }
}

async function gemini(contents: unknown[], sticky?: string, skip: string[] = [], noTools = false) {
  const errs: string[] = [];
  const all = (await models()).filter((m) => !skip.includes(m));
  const list = sticky ? [sticky, ...all.filter((m) => m !== sticky)] : all;
  for (const m of list) {
    try {
      const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent`, {
        method: "POST", headers: { "Content-Type": "application/json", "x-goog-api-key": GEMINI_KEY }, signal: AbortSignal.timeout(40000),
        body: JSON.stringify({ systemInstruction: { parts: [{ text: SYSTEM }] }, contents, tools: TOOLS, ...(noTools ? { toolConfig: { functionCallingConfig: { mode: "NONE" } } } : {}), generationConfig: { temperature: 0.2, thinkingConfig: { thinkingLevel: "low" } } }),
      });
      if (r.ok) return { model: m, data: await r.json() };
      errs.push(`${m}: ${r.status} ${(await r.text()).slice(0, 120)}`);
      if (![429, 500, 503, 404].includes(r.status)) break;
    } catch (e) { errs.push(`${m}: ${(e as Error).name}`); }
    if (sticky) break; // thought signatures are model-specific: don't switch models mid-turn
  }
  throw new Error("AI model unavailable (Gemini busy or quota hit), please retry in a minute. " + errs.join(" | "));
}

async function chat(body: { messages: { role: string; text: string }[] }) {
  if (!(await geminiKey())) throw new Error("GEMINI_API_KEY not set");
  const contents: any[] = (body.messages ?? []).slice(-16).map((m) => ({ role: m.role === "user" ? "user" : "model", parts: [{ text: m.text }] }));
  const actions: unknown[] = [], trace: unknown[] = [];
  let model = "";
  const t0 = Date.now(), base = [...contents], skip: string[] = [];
  for (let step = 0; step < 10; step++) {
    const last = step === 9 || Date.now() - t0 > 80000;
    if (last && model) contents[contents.length - 1].parts.push({ text: "Stop querying. Answer now using only the data already retrieved; say clearly what is still unknown." });
    let g;
    try { g = await gemini(contents, model || undefined, skip, last && !!model); }
    catch (e) {
      // model hit quota/overload mid-answer: restart the answer once on another model (thought signatures are model-specific)
      if (model && skip.length < 2) { skip.push(model); trace.push({ tool: "model_restart", args: { from: model }, ok: true }); model = ""; contents.length = 0; contents.push(...base); continue; }
      throw e;
    }
    const { model: m, data } = g;
    model = m;
    const content = data.candidates?.[0]?.content;
    if (!content?.parts) return { reply: "I could not generate an answer (empty model response). Please rephrase.", actions, trace, model };
    contents.push(content);
    const calls = content.parts.filter((p: any) => p.functionCall);
    if (!calls.length) {
      const reply = content.parts.filter((p: any) => !p.thought).map((p: any) => p.text ?? "").join("").trim();
      return { reply, actions, trace, model };
    }
    const responses = [];
    for (const p of calls) {
      const { name, args, id } = p.functionCall;
      const result = await runTool(name, args ?? {}, actions);
      trace.push({ tool: name, args, ok: !(result as any)?.error, error: (result as any)?.error });
      responses.push({ functionResponse: { name, id, response: { result } } });
    }
    contents.push({ role: "user", parts: responses });
  }
  return { reply: "I could not finish this analysis. Please ask a narrower question (one campaign or one metric).", actions, trace, model };
}

// ---------- seed: load the original RISA sponsor workbook (public Drive file), de-duplicate by stable IDs ----------
const SOURCE_XLSX = "https://drive.usercontent.google.com/download?id=1-4G9XdDr6KwHvLc0igBXoPlzuWwwbDOf&export=download&confirm=t";
const SHEETS: [string, string, string][] = [
  ["Brands", "brands", "brand_id"], ["Sponsor contacts", "sponsor_contacts", "contact_id"],
  ["Sponsor interactions", "sponsor_interactions", "interaction_id"], ["Brand qualification", "brand_qualification", "history_id"],
  ["Partner opportunities", "partner_opportunities", "opportunity_id"], ["Opportunity history", "opportunity_history", "history_id"],
  ["Sponsor activations", "sponsor_activations", "activation_id"],
];
const excelToIst = (v: number) => new Date(Math.round((v - 25569) * 86400) * 1000).toISOString().slice(0, 19) + "+05:30";
async function seed(reset: boolean) {
  const mod: any = await import("npm:xlsx@0.18.5"); const XLSX = mod.default ?? mod;
  const buf = new Uint8Array(await (await fetch(SOURCE_XLSX)).arrayBuffer());
  const wb = XLSX.read(buf, { type: "array" });
  const report: Record<string, unknown> = {};
  if (reset) {
    for (const t of ["sponsor_activations", "opportunity_history", "partner_opportunities", "brand_qualification", "sponsor_interactions", "sponsor_contacts", "brands"]) {
      await must(db.from(t).delete().neq(SHEETS.find((s) => s[1] === t)![2], "__none__"));
    }
  }
  for (const [sheet, table, pk] of SHEETS) {
    const raw: any[] = XLSX.utils.sheet_to_json(wb.Sheets[sheet], { raw: true });
    const seen = new Set<string>(); const rows: any[] = [];
    for (const r of raw) {
      if (seen.has(r[pk])) continue; seen.add(r[pk]);
      for (const k of Object.keys(r)) if ((k.endsWith("_at")) && typeof r[k] === "number") r[k] = excelToIst(r[k]);
      rows.push(r);
    }
    for (let i = 0; i < rows.length; i += 500) await must(db.from(table).upsert(rows.slice(i, i + 500), { onConflict: pk, ignoreDuplicates: true }));
    report[table] = { source_rows: raw.length, loaded_unique: rows.length, duplicates_removed: raw.length - rows.length };
  }
  await log("dataset", "sponsor", "seeded " + JSON.stringify(report), "seed");
  return report;
}

// ---------- router ----------
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const url = new URL(req.url);
  const path = url.pathname.replace(/^.*\/api/, "") || "/";
  const seg = path.split("/").filter(Boolean);
  const body = ["POST", "PATCH"].includes(req.method) ? await req.json().catch(() => ({})) : {};
  try {
    if (seg[0] === "health") return json({ ok: true });
    if (seg[0] === "seed" && req.method === "POST") {
      const { data: tok } = await db.rpc("get_app_secret", { n: "SEED_TOKEN" });
      if (!tok || (body as any).token !== tok) return json({ error: "forbidden" }, 403);
      return json(await seed(!!(body as any).reset));
    }
    if (seg[0] === "dashboard") return json(await must(db.rpc("dashboard", { as_of: url.searchParams.get("as_of") || null })));
    if (seg[0] === "chat" && req.method === "POST") return json(await chat(body));
    if (seg[0] === "confirm" && req.method === "POST") {
      const { type, payload } = body as { type: string; payload: Record<string, unknown> };
      if (type === "task") return json(await createTask(payload, "ai_copilot"));
      if (type === "campaign_decision") return json(await updateCampaign(String(payload.sponsor_campaign_id), { decision: payload.decision, decision_note: payload.decision_note }, "ai_copilot"));
      if (type === "opportunity_update") return json(await updateOpportunity(String(payload.opportunity_id), payload, "ai_copilot"));
      return json({ error: "unknown action" }, 400);
    }
    if (seg[0] === "campaigns") {
      if (req.method === "GET") return json(await must(db.from("sponsor_campaigns").select("*").order("sponsor_campaign_id")));
      if (req.method === "PATCH" && seg[1]) return json(await updateCampaign(seg[1], body));
      if (req.method === "POST") {
        const rows = await must(db.from("sponsor_campaigns").select("sponsor_campaign_id"));
        const id = "SC" + String(Math.max(...rows.map((r: any) => Number(r.sponsor_campaign_id.slice(2)) || 0)) + 1).padStart(2, "0");
        const c = await must(db.from("sponsor_campaigns").insert({ ...body, sponsor_campaign_id: id, budget_is_simulated: true }).select().single());
        await log("campaign", id, "created", "app");
        return json(c);
      }
    }
    if (seg[0] === "opportunities") {
      if (req.method === "GET") return json(await must(db.from("v_opportunities_current").select("*").order("opportunity_id")));
      if (req.method === "PATCH" && seg[1]) return json(await updateOpportunity(seg[1], body));
      if (req.method === "POST") {
        const b = body as Record<string, any>;
        const brand = await must(db.from("brands").select("*").eq("brand_id", b.brand_id).single());
        const camp = await must(db.from("sponsor_campaigns").select("*").eq("sponsor_campaign_id", b.sponsor_campaign_id).single());
        const id = "O-APP-" + crypto.randomUUID().slice(0, 6);
        const name = `${brand.brand_name} festival partnership`;
        await must(db.from("partner_opportunities").insert({ opportunity_id: id, opportunity_name: name, brand_id: brand.brand_id, brand_name: brand.brand_name, sponsor_campaign_id: camp.sponsor_campaign_id, originating_campaign_name: camp.campaign_name, support_type: b.support_type ?? "cash" }));
        await must(db.from("opportunity_history").insert({ history_id: "OH-APP-" + crypto.randomUUID().slice(0, 8), opportunity_id: id, opportunity_name: name, brand_id: brand.brand_id, brand_name: brand.brand_name, stage: "prospecting", proposed_value_inr: Number(b.proposed_value_inr) || 0, confirmed_value_inr: 0, owner_name: b.owner_name ?? camp.owner_name, changed_via: "app" }));
        await log("opportunity", id, "created", "app");
        return json({ opportunity_id: id });
      }
    }
    if (seg[0] === "opportunity_history" && seg[1]) return json(await must(db.from("opportunity_history").select("*").eq("opportunity_id", seg[1]).order("effective_at")));
    if (seg[0] === "brands") return json(await must(db.from("brands").select("brand_id,brand_name,industry").order("brand_name")));
    if (seg[0] === "team") return json(await must(db.from("team").select("*").order("owner_id")));
    if (seg[0] === "initiatives") {
      if (req.method === "GET") return json(await must(db.from("initiatives").select("*").order("rank")));
      if (req.method === "PATCH" && seg[1]) {
        const allowed = ["spent_inr", "status", "decision", "budget_inr", "owner_name"];
        const row: Record<string, unknown> = { updated_at: new Date().toISOString() };
        for (const k of allowed) if ((body as any)[k] !== undefined) row[k] = (body as any)[k];
        const r = await must(db.from("initiatives").update(row).eq("initiative_id", seg[1]).select().single());
        await log("initiative", seg[1], JSON.stringify(row));
        return json(r);
      }
    }
    if (seg[0] === "tasks") {
      if (req.method === "GET") return json(await must(db.from("tasks").select("*").order("status").order("due_date")));
      if (req.method === "POST") return json(await createTask(body));
      if (req.method === "PATCH" && seg[1]) {
        const allowed = ["title", "owner_name", "due_date", "status", "priority", "notes", "sponsor_campaign_id", "initiative_id"];
        const row: Record<string, unknown> = { updated_at: new Date().toISOString() };
        for (const k of allowed) if ((body as any)[k] !== undefined) row[k] = (body as any)[k] === "" ? null : (body as any)[k];
        const r = await must(db.from("tasks").update(row).eq("task_id", seg[1]).select().single());
        await log("task", seg[1], JSON.stringify(row));
        return json(r);
      }
      if (req.method === "DELETE" && seg[1]) { await must(db.from("tasks").delete().eq("task_id", seg[1])); await log("task", seg[1], "deleted"); return json({ ok: true }); }
    }
    if (seg[0] === "changes") return json(await must(db.from("change_log").select("*").order("at", { ascending: false }).limit(30)));
    return json({ error: "not found" }, 404);
  } catch (e) {
    return json({ error: String((e as Error).message ?? e) }, 500);
  }
});
