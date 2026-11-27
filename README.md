# Sponsorship Growth Center: RISA Labs Growth APM Assignment

**Candidate:** Shreysi · IIT Kharagpur · 23GG10043
**Challenge chosen:** B, Sponsorship Growth (maximise sponsorship cash collected before the fest)
**City:** Bengaluru

| Deliverable | Where |
|---|---|
| 3-slide strategy PDF | `docs/Shreysi_RISA_Growth_APM_Strategy.pdf` |
| Live product (dashboard + campaign/task manager + AI analyst) | https://risa-growth-center.onrender.com |
| API (Supabase Edge Function) | `https://vorlxrecustosrfxeczg.supabase.co/functions/v1/api` |
| Source code | https://github.com/Shreysi005/risa-growth-center (`web/index.html`, `supabase/functions/api/index.ts`, `supabase/schema.sql`) |

---

## 1. What the product does

| Brief requirement | How it is met |
|---|---|
| **Measure performance** | Overview tab: brand funnel (researched → contacted → positive/intro → meeting → qualified → opportunity → proposal → confirmed) with step conversion, confirmed value and partnerships vs the dated target version, weighted pipeline, projected total, cash-type vs in-kind, weekly confirmed trend vs goal, owner and industry splits. A **snapshot date** replays any past day (end of day IST) without leaking later records. |
| **Diagnose performance** | Auto diagnosis: biggest funnel drop-off, campaigns to scale or stop with the evidence behind each, gap to goal, and a stale-pipeline warning after the event date. The Campaigns tab shows per-campaign funnel, win rate, value, weighted open pipeline, budget and ₹ per ₹1. |
| **Support decisions** | A rule-based flag per campaign (stop if ≥5 opportunities and 0 confirmed; scale if win rate ≥50%; keep 25–50%; change <25%; "insufficient data" under 3 opportunities). The owner records the final decision and a note. The 5 Bets tab holds the strategy's scale/change/stop thresholds with budget vs spend. |
| **Manage execution** | Edit campaign budget/decision, add campaigns, move opportunity stages and values (each edit writes a **new history version**, so analytics update and history is kept), add opportunities, and create/assign/update/delete tasks with owners, due dates, priorities and links. Every change is written to a change log (Activity tab). |
| **Embedded AI Growth Analyst** | Gemini with function calling over the live database: `get_dashboard`, `run_sql` (read-only), `propose_task`, `propose_campaign_decision`, `propose_opportunity_update`. Proposals appear as cards and are saved **only after the user clicks Confirm**. Each answer shows its evidence (the SQL it ran). Follow-ups use the conversation history. |

### Architecture
```
Browser (web/index.html, static)  ──HTTPS──▶  Supabase Edge Function "api" (Deno)
                                                ├─ REST: dashboard, campaigns, opportunities, tasks, initiatives, changes
                                                ├─ /chat → Gemini (function calling) → tools → Postgres
                                                └─ /seed → downloads the original RISA workbook, de-duplicates, loads
                                              Supabase Postgres (RLS on; secrets in a private schema)
```
* The browser never touches the database or the Gemini key. The key sits in `private.app_secrets`, which only the service role can read.
* The AI's SQL runs through `run_readonly_sql`, owned by a SELECT-only role: one statement, 8-second timeout, 300-row cap. It cannot modify data. Changes go only through the confirm endpoint.

## 2. Data handling (source dataset rules applied)
Source: `Sponsor Dataset.xlsx` (CampusFest 2025, fictional, 15 Jan–20 Apr 2025). The app loads it straight from the original file.

| Rule in the dataset readme | Implementation |
|---|---|
| Duplicate rows from import retries | De-duplicated by stable ID on load: 3 interactions, 1 qualification row and 2 opportunity-history rows removed (953→950, 434→433, 230→228). |
| Histories are full-state versions; use the latest version at or before the cutoff | `opp_state(cutoff)` and `qual_state(cutoff)` use `DISTINCT ON … ORDER BY effective_at DESC`. Raw history rows are never summed. |
| Selected date = end of that day in IST; no leakage | `as_of_cutoff(date)` = next midnight in Asia/Kolkata. Every metric filters `occurred_at/effective_at <= cutoff`. |
| Different populations (attempts, contacts, responding brands, qualified brands, confirmed partnerships) | Brand funnel counts distinct `brand_id`, attempts count distinct `attempt_id`, opportunities count distinct `opportunity_id`. A positive reply is never treated as qualified or confirmed. |
| Confirmed value ≠ cash received; activations ≠ causal uplift | Labelled throughout the UI. The AI is instructed to say that the data cannot answer cash-in-bank or causal questions. |
| Campaign association is observational | Opportunities are credited to the `originating_campaign` recorded at creation (never overwritten). |

**Check:** dashboard totals match an independent pandas calculation: 180 brands, 79 positive, 60 meetings, 60 qualified (latest state), 58 opportunities, 46 reached proposal, 24 confirmed, ₹22.4L confirmed value (₹20.0L cash-type, ₹2.4L in-kind), 8 lost or withdrawn.

### Simulated or assumed fields (clearly separated from source data)
| Field | Value | Why |
|---|---|---|
| `sponsor_campaigns.budget_inr` (2025) | SC01 ₹60k, SC02 ₹25k, SC03 ₹80k, SC04 ₹30k, SC05 ₹50k, SC06 ₹15k | The source has no spend. Needed for cost per deal and ₹ per ₹1. Flagged `budget_is_simulated`. |
| `targets.confirmed_value_goal_inr` | ₹18L launch, ₹26L revised | The source gives count goals only. Value = goal count × ~₹90–93k average deal. |
| `stage_probability` | prospecting 0.43, contacted 0.48, proposal 0.54, negotiating 0.64 | Derived from 2025 history (share of opportunities reaching each stage that were ever confirmed: 25 of 58/52/46/39). |
| `initiatives` (5 bets) | See section 4 | The team's forward plan for the Bengaluru fest. |

## 3. Slide 1 model: research, assumptions, calculations

### 2025 evidence (source data, de-duplicated)
| Channel | Brands touched | Meetings (brands) | Opportunities | Confirmed (latest) | Brand→confirmed |
|---|---|---|---|---|---|
| Warm Partner Introductions | 8 | 8 | 9 | 8 | 100% |
| Creator Network Referrals | 19 | 15 | 9 | 9 | 47% |
| Partner Interest Form | 17 | 13 | 7 | 7 | 41% |
| Brand Leader LinkedIn | 37 | 10 | 12 | 0 (1 confirmed, then withdrawn) | 0% |
| Brand Discovery Email | 91 (224 attempts, 7 opt-outs) | 7 | 11 | 0 | 0% |
| Past Conversation Revival | 20 | 7 | 10 | 0 | 0% |

Other base rates: average won deal ₹93,333 (₹35k–₹2L, n=24). Median 10 days from opportunity creation to first confirmation. Stage→confirmed rates as above.

### Why Bengaluru (sourced)
* Bengaluru has 15,800+ active startups, about 95% of Karnataka's (Tracxn data reported by Analytics India Magazine, 2025).
* Bengaluru startups raised the most of any Indian hub in 2025, about $4.5B across ~300 deals (Inc42 Annual Indian Startup Trends Report 2025).
* Our winning channels (intros, creators, inbound) depend on a dense local network of founders, alumni and incubators. The trade-off is more competing fests and higher creator and venue costs.

### Funnel formula (per source)
`conversations = prospects × conversation rate` → `proposals = conversations × proposal rate` → `signed = proposals × close rate` → `signed ₹ = signed × avg deal` → `cash ₹ = signed ₹ × 92% cash-type share × collection rate (85% base / 92% stretch)`

| Source | Prospects | Conv. | Proposal | Close | Avg deal | Base signed | Base cash |
|---|---|---|---|---|---|---|---|
| Alumni & incubator warm intros | 40 | 85% | 70% | 55% | ₹1.00L | 13.1 deals · ₹13.09L | ₹10.24L |
| 2025 partners renewal + upsell | 24 | 85% | 80% | 55% | ₹1.10L | 9.0 · ₹9.87L | ₹7.72L |
| Creator co-sponsor referrals | 45 | 75% | 55% | 55% | ₹0.85L | 10.2 · ₹8.68L | ₹6.79L |
| Bengaluru startup inbound | 50 | 75% | 45% | 50% | ₹0.70L | 8.4 · ₹5.91L | ₹4.62L |
| AI-personalised LinkedIn (test) | 120 | 15% | 40% | 15% | ₹1.00L | 1.1 · ₹1.08L | ₹0.84L |
| **Base total** | **279** | | | | | **41.8 · ₹38.63L** | **₹30.21L** |
| **Stretch total** (55/24/60/70/160 prospects; higher rates and deal sizes, see `scripts/model.py`) | **369** | | | | | **72.8 · ₹76.83L** | **₹65.03L** |

**Why the numbers are credible:** every close rate is set below its observed 2025 rate (shrunk for small samples). Cold channels are assumed near zero. The riskiest input, the renewal rate, has no history and is flagged on slide 2. **Capacity limit:** base needs 144 conversations ≈ 3 meetings per owner per week for 5 owners over 10 weeks (2025 held 60 meetings). Stretch needs ~208, so add 3 associates or land a ₹10L+ title sponsor. **Cost:** ₹2.95L budget → ₹7.1k per signed deal, ≈₹0.10 per ₹1 collected.

## 4. Prioritisation framework (slide 2)
`Score = expected signed ₹ (base) × confidence ÷ team-weeks ÷ 100,000`. Confidence reflects the 2025 evidence: 0.9 for strong evidence, down to 0.3 where the evidence is contrary.

| # | Bet | Expected ₹ | Budget | Team-weeks | Confidence | Score | Call |
|---|---|---|---|---|---|---|---|
| 1 | Past-sponsor renewal + upsell | ₹9.87L | ₹40k | 4 | 0.7 | 1.73 | Double down |
| 2 | Alumni & incubator warm intros | ₹13.09L | ₹70k | 8 | 0.9 | 1.47 | Double down |
| 3 | Creator co-sponsor bundles | ₹8.68L | ₹1.0L | 8 | 0.8 | 0.87 | Scale |
| 4 | Bengaluru startup inbound packages | ₹5.91L | ₹60k | 6 | 0.7 | 0.69 | Scale |
| 5 | AI-personalised LinkedIn (capped test) | ₹1.08L | ₹25k | 4 | 0.3 | 0.08 | Test only |

Rejected: mass cold email (0 deals from 91 brands and 224 attempts, 7 opt-outs), dormant revival (0 of 10 opportunities), sponsorship agencies or paid ads (commission, no evidence). Overlap is handled by crediting each brand to its first sourcing channel.

## 5. AI Growth Analyst: design and testing
* **Model:** Google Gemini via the AI Studio API (`gemini-3-flash-preview`, falling back to `gemini-3.5-flash-lite`, `gemini-3.8-flash` and `gemini-3.5-flash`; the list is configurable in `private.app_secrets`). Low thinking level, 40-second per-call timeout, 100-second answer budget. It stays on one model within a turn because thought signatures are model-specific.
* **Grounding:** the system prompt holds the schema, the dataset rules and honesty rules, and every number must come from a tool call. "As of" questions use the same cutoff functions as the dashboard.
* **Insight → action:** `propose_*` tools return a pending card. **Confirm** calls `/confirm`, which writes to the database (tagged `ai_copilot` in tasks and the change log) and refreshes the dashboard.

Test log (live endpoint):
| Question | Result |
|---|---|
| "Which campaign has the best opportunity win rate and how far are we from the confirmed partnerships goal?" | Creator Referrals and Partner Form at 100% (9/9, 7/7), Warm Intros 89% (8/9). 24 of 28, 4 short; cited dashboard. ✅ |
| "How much sponsorship cash has actually reached our bank account?" | "The data cannot answer this." Explained that confirmed value ≠ deposits, gave ₹20.0L cash-type / ₹2.4L in-kind as context, and named the missing data (payments table). ✅ |
| "As of 2025-03-01, how many partnerships were confirmed? And create a task for Kabir Shah to pause Brand Discovery Email by next Friday." | 10 confirmed (₹9.15L) as of that date, matching the dashboard snapshot. Produced a task proposal card (owner, due date, SC01, evidence note). **Confirm** saved it as task #5 tagged `ai_copilot` and logged it. ✅ (On this run the preview model hit its rate limit mid-answer; the analyst restarted on the backup model automatically.) |
| Bug found in testing | A trailing `;` plus a newline tripped the one-statement guard, and a weaker fallback model could wander. Fixed by trimming in SQL, forcing a final answer at the step/time limit, and keeping proposals across a model restart. |

## 6. Setup (reproduce in ~10 minutes)
1. Create a Supabase project. In the SQL editor run `supabase/schema.sql`, then insert your secrets into `private.app_secrets` (`GEMINI_API_KEY`, `SEED_TOKEN`, optional `GEMINI_MODELS`).
2. Deploy the function: `supabase functions deploy api --no-verify-jwt` (source in `supabase/functions/api/index.ts`).
3. Load the data: `curl -X POST <project>/functions/v1/api/seed -d '{"token":"<SEED_TOKEN>"}'` (add `"reset":true` to restore the original data after testing).
4. Set `API` at the top of the script in `web/index.html` to your function URL and host the folder on any static host (Render static site, Vercel, Netlify, or open the file locally).

## 7. Tools used
| Tool | Plan | Used for |
|---|---|---|
| Supabase | Free | Postgres, Edge Function (Deno), pg_net for server-side tests |
| Google AI Studio / Gemini API | Free tier key | Chatbot model |
| Render | Free static site | Hosting `web/` (auto-deploys on every push to `main`) |
| SheetJS (`xlsx` 0.18.5, npm) | Open source | Parsing the source workbook inside the edge function |
| Python (pandas, Playwright) | Open source | Independent check of metrics, funnel model, slide PDF rendering, UI screenshots |
| Claude (Anthropic) | AI assistant | Pair-built the code, SQL, model and slides. All numbers were re-verified against the source data with independent pandas scripts. |

No templates were reused. All code was written for this assignment.

## 8. Known limitations
* **No authentication**, so anyone with the link can edit (fine for a demo, not for production). The fix is Supabase Auth plus per-role RLS.
* Budgets and value goals are **simulated**. There is no actual spend or bank-receipt data, so "cash collected" in the plan is modelled, not observed.
* The 2025 event is over, so open pipeline in the dataset is stale. The UI and the AI both say so.
* **Free Gemini key limits:** with the free tier, `gemini-3-flash-preview` returns 429 if several questions arrive within a minute, and newer flash models were overloaded (503) on the build day. The analyst then restarts on `gemini-3.5-flash-lite`, which is faster but weaker on multi-part questions. Enabling billing on the key (a few rupees for a review session) removes this.
* Gemini preview models can be rate-limited or overloaded. The app falls back across models and tells the user to retry if all are busy. The free tier also has daily quotas.
* Small samples: warm intros n=8, so its 100% win rate is shrunk heavily in the plan.
* The rule-based campaign flag is a heuristic, not a statistical test. With n<10 it shows a direction, not proof.
* The attendee dataset was not used (Challenge B only). Sponsor activations are shown only as associations.

## 9. Sources
* RISA Labs Growth APM Assignment brief and Sponsor Dataset (CampusFest 2025, fictional), provided by the IIT Kharagpur CDC.
* Analytics India Magazine, "Karnataka's 2025 Funding Trends Hint at a Tougher Break Ahead for Startups" (Tracxn data): https://analyticsindiamag.com/ai-startups/karnatakas-2025-funding-trends-hint-at-a-tougher-break-for-startups-ahead
* Inc42, "Bengaluru Regains The Crown Of India's Top Startup Hub" (Annual Indian Startup Trends Report 2025): https://inc42.com/features/bengaluru-regains-the-crown-of-indias-top-startup-hub/
