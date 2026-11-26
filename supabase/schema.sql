-- Sponsorship Growth Center: full schema + seed config (Supabase / Postgres 17)
-- Run in the Supabase SQL editor, then deploy supabase/functions/api and POST /seed to load the RISA workbook.
-- check_function_bodies off lets functions be created in any order.
set check_function_bodies = off;
create extension if not exists pg_net;

create table if not exists public.brand_qualification (history_id text, brand_id text, brand_name text, qualification_status text, reason text, sponsor_campaign_id text, source_campaign_name text, effective_at timestamp with time zone, primary key (history_id));
create table if not exists public.brands (brand_id text, brand_name text, industry text, owner_id text, owner_name text, created_at timestamp with time zone, primary key (brand_id));
create table if not exists public.change_log (id bigserial, entity text, entity_id text, change text, at timestamp with time zone default now(), via text, primary key (id));
create table if not exists public.event_info (event_name text, history_start date, history_end date, event_starts_at timestamp with time zone, event_ends_at timestamp with time zone, timezone text, currency text, fictional boolean);
create table if not exists public.initiatives (initiative_id text, rank integer, name text, concept text, owner_name text, budget_inr bigint, spent_inr bigint default 0, target_signed_inr bigint, target_deals numeric, target_prospects integer, leading_kpi text, scale_rule text, change_rule text, stop_rule text, status text default 'planned'::text, decision text default 'test'::text, linked_campaign_id text, updated_at timestamp with time zone default now(), primary key (initiative_id));
create table if not exists public.opportunity_history (history_id text, opportunity_id text, opportunity_name text, brand_id text, brand_name text, stage text, proposed_value_inr bigint, confirmed_value_inr bigint default 0, owner_id text, owner_name text, effective_at timestamp with time zone default now(), changed_via text default 'source_data'::text, primary key (history_id));
create table if not exists public.partner_opportunities (opportunity_id text, opportunity_name text, brand_id text, brand_name text, primary_contact_id text, primary_contact_name text, sponsor_campaign_id text, originating_campaign_name text, support_type text, created_at timestamp with time zone default now(), primary key (opportunity_id));
create table if not exists public.sponsor_activations (activation_id text, brand_id text, brand_name text, opportunity_id text, opportunity_name text, attendee_campaign_id text, attendee_campaign_name text, activation_note text, linked_at timestamp with time zone, primary key (activation_id));
create table if not exists public.sponsor_campaigns (sponsor_campaign_id text, campaign_name text, channel text, objective text, audience text, owner_id text, owner_name text, planned_start_at timestamp with time zone, planned_end_at timestamp with time zone, created_at timestamp with time zone default now(), budget_inr bigint default 0, budget_is_simulated boolean default true, status text default 'active'::text, decision text default 'keep'::text, decision_note text, updated_at timestamp with time zone default now(), primary key (sponsor_campaign_id));
create table if not exists public.sponsor_contacts (contact_id text, contact_name text, job_title text, brand_id text, brand_name text, created_at timestamp with time zone, primary key (contact_id));
create table if not exists public.sponsor_interactions (interaction_id text, attempt_id text, origin_interaction_id text, brand_id text, brand_name text, contact_id text, contact_name text, sponsor_campaign_id text, campaign_name text, channel text, event_type text, outcome text, summary text, occurred_at timestamp with time zone, owner_id text, primary key (interaction_id));
create table if not exists public.stage_probability (stage text, win_probability numeric, basis text, primary key (stage));
create table if not exists public.targets (effective_at timestamp with time zone, qualified_brands_goal integer, confirmed_partnerships_goal integer, target_version text, confirmed_value_goal_inr bigint, is_simulated_value_goal boolean default true, primary key (effective_at));
create table if not exists public.tasks (task_id bigserial, title text, owner_name text, due_date date, status text default 'todo'::text, priority text default 'medium'::text, sponsor_campaign_id text, opportunity_id text, initiative_id text, notes text, source text default 'manual'::text, created_at timestamp with time zone default now(), updated_at timestamp with time zone default now(), primary key (task_id));
create table if not exists public.team (owner_id text, owner_name text, primary key (owner_id));

CREATE OR REPLACE FUNCTION public.as_of_cutoff(as_of date)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE
AS $function$
  select case when as_of is null then now() else ((as_of + 1)::timestamp at time zone 'Asia/Kolkata') end $function$
;

CREATE OR REPLACE FUNCTION public.campaign_metrics(cutoff timestamp with time zone DEFAULT now())
 RETURNS TABLE(sponsor_campaign_id text, campaign_name text, channel text, owner_name text, status text, decision text, budget_inr bigint, budget_is_simulated boolean, brands_touched bigint, outreach_attempts bigint, replied_brands bigint, positive_brands bigint, meetings_held_brands bigint, opt_outs bigint, qualified_brands bigint, opportunities bigint, proposals_reached bigint, confirmed bigint, confirmed_value_inr numeric, open_pipeline_inr numeric, weighted_pipeline_inr numeric, lost_or_withdrawn bigint, opp_win_rate numeric, brand_to_confirmed_rate numeric, cost_per_confirmed_inr numeric, value_per_budget_rupee numeric, recommendation text, recommendation_reason text)
 LANGUAGE sql
 STABLE
AS $function$
with i as (select * from sponsor_interactions where occurred_at <= cutoff),
ia as (select i.sponsor_campaign_id,
   count(distinct brand_id) brands_touched,
   count(distinct attempt_id) filter (where event_type='outreach_sent') outreach_attempts,
   count(distinct brand_id) filter (where event_type in ('replied','introduction_received','web_inbound')) replied_brands,
   count(distinct brand_id) filter (where (event_type='replied' and outcome='positive') or event_type in ('introduction_received','web_inbound')) positive_brands,
   count(distinct brand_id) filter (where event_type='meeting_held') meetings_held_brands,
   count(*) filter (where event_type='opt_out') opt_outs
  from i group by 1),
q as (select qs.sponsor_campaign_id, count(*) filter (where qualification_status='qualified') qualified_brands from qual_state(cutoff) qs group by 1),
os as (select * from opp_state(cutoff)),
reached as (select distinct h.opportunity_id from opportunity_history h where h.effective_at<=cutoff and h.stage in ('proposal_sent','negotiating','partner_confirmed')),
o as (select os.sponsor_campaign_id, count(*) opportunities,
   count(*) filter (where os.opportunity_id in (select opportunity_id from reached)) proposals_reached,
   count(*) filter (where os.stage='partner_confirmed') confirmed,
   coalesce(sum(os.confirmed_value_inr) filter (where os.stage='partner_confirmed'),0) confirmed_value_inr,
   coalesce(sum(os.proposed_value_inr) filter (where os.stage in ('prospecting','contacted','proposal_sent','negotiating')),0) open_pipeline_inr,
   coalesce(sum(os.proposed_value_inr*sp.win_probability) filter (where os.stage in ('prospecting','contacted','proposal_sent','negotiating')),0) weighted_pipeline_inr,
   count(*) filter (where os.stage in ('lost','withdrawn')) lost_or_withdrawn
  from os left join stage_probability sp on sp.stage=os.stage group by 1)
select c.sponsor_campaign_id, c.campaign_name, c.channel, c.owner_name, c.status, c.decision, c.budget_inr, c.budget_is_simulated,
  coalesce(ia.brands_touched,0), coalesce(ia.outreach_attempts,0), coalesce(ia.replied_brands,0), coalesce(ia.positive_brands,0), coalesce(ia.meetings_held_brands,0), coalesce(ia.opt_outs,0),
  coalesce(q.qualified_brands,0), coalesce(o.opportunities,0), coalesce(o.proposals_reached,0), coalesce(o.confirmed,0), coalesce(o.confirmed_value_inr,0), coalesce(o.open_pipeline_inr,0), round(coalesce(o.weighted_pipeline_inr,0)), coalesce(o.lost_or_withdrawn,0),
  round(o.confirmed::numeric/nullif(o.opportunities,0),3),
  round(o.confirmed::numeric/nullif(ia.brands_touched,0),3),
  round(c.budget_inr::numeric/nullif(o.confirmed,0)),
  round(o.confirmed_value_inr/nullif(c.budget_inr,0),2),
  case when coalesce(o.opportunities,0)>=5 and coalesce(o.confirmed,0)=0 then 'stop'
       when coalesce(o.opportunities,0)<3 then 'insufficient data'
       when o.confirmed::numeric/o.opportunities>=0.5 then 'scale'
       when o.confirmed::numeric/o.opportunities>=0.25 then 'keep'
       else 'change' end,
  case when coalesce(o.opportunities,0)>=5 and coalesce(o.confirmed,0)=0 then coalesce(o.opportunities,0)||' opportunities, 0 confirmed'
       when coalesce(o.opportunities,0)<3 then 'fewer than 3 opportunities'
       else round(100.0*o.confirmed/o.opportunities)||'% opportunity win rate ('||o.confirmed||'/'||o.opportunities||')' end
from sponsor_campaigns c left join ia on ia.sponsor_campaign_id=c.sponsor_campaign_id left join q on q.sponsor_campaign_id=c.sponsor_campaign_id left join o on o.sponsor_campaign_id=c.sponsor_campaign_id
where c.created_at <= cutoff
order by c.sponsor_campaign_id $function$
;

CREATE OR REPLACE FUNCTION public.dashboard(as_of date DEFAULT NULL::date)
 RETURNS json
 LANGUAGE plpgsql
 STABLE
AS $function$
declare cutoff timestamptz := as_of_cutoff(as_of); r json; hs date; he date;
begin
select history_start, coalesce(as_of, history_end) into hs, he from event_info limit 1;
select json_build_object(
 'as_of', coalesce(as_of::text,'latest'), 'cutoff', cutoff,
 'target', (select row_to_json(t) from (select * from targets where effective_at<=cutoff order by effective_at desc limit 1) t),
 'kpis', (select json_build_object(
    'brands_in_research', (select count(*) from brands where created_at<=cutoff),
    'brands_contacted', (select count(distinct brand_id) from sponsor_interactions where occurred_at<=cutoff),
    'positive_brands', (select count(distinct brand_id) from sponsor_interactions where occurred_at<=cutoff and ((event_type='replied' and outcome='positive') or event_type in ('introduction_received','web_inbound'))),
    'meetings_held_brands', (select count(distinct brand_id) from sponsor_interactions where occurred_at<=cutoff and event_type='meeting_held'),
    'qualified_brands', (select count(*) from qual_state(cutoff) where qualification_status='qualified'),
    'opportunities', (select count(*) from opp_state(cutoff)),
    'proposals_reached', (select count(distinct opportunity_id) from opportunity_history where effective_at<=cutoff and stage in ('proposal_sent','negotiating','partner_confirmed')),
    'confirmed_partnerships', (select count(*) from opp_state(cutoff) where stage='partner_confirmed'),
    'confirmed_value_inr', (select coalesce(sum(confirmed_value_inr),0) from opp_state(cutoff) where stage='partner_confirmed'),
    'confirmed_cash_type_inr', (select coalesce(sum(confirmed_value_inr),0) from opp_state(cutoff) where stage='partner_confirmed' and support_type='cash'),
    'confirmed_in_kind_inr', (select coalesce(sum(confirmed_value_inr),0) from opp_state(cutoff) where stage='partner_confirmed' and support_type='in_kind'),
    'open_pipeline_inr', (select coalesce(sum(proposed_value_inr),0) from opp_state(cutoff) where stage in ('prospecting','contacted','proposal_sent','negotiating')),
    'weighted_pipeline_inr', (select round(coalesce(sum(o.proposed_value_inr*sp.win_probability),0)) from opp_state(cutoff) o left join stage_probability sp on sp.stage=o.stage where o.stage in ('prospecting','contacted','proposal_sent','negotiating')),
    'lost_or_withdrawn', (select count(*) from opp_state(cutoff) where stage in ('lost','withdrawn')),
    'total_budget_inr', (select coalesce(sum(budget_inr),0) from sponsor_campaigns where created_at<=cutoff))),
 'stages', (select json_agg(s order by s.ord) from (select stage, count(*) n, sum(proposed_value_inr) proposed_inr, sum(confirmed_value_inr) confirmed_inr, array_position(array['prospecting','contacted','proposal_sent','negotiating','partner_confirmed','lost','withdrawn'],stage) ord from opp_state(cutoff) group by stage) s),
 'campaigns', (select json_agg(c) from campaign_metrics(cutoff) c),
 'owners', (select json_agg(x) from (select owner_name, count(*) opportunities, count(*) filter (where stage='partner_confirmed') confirmed, coalesce(sum(confirmed_value_inr),0) confirmed_inr, coalesce(sum(proposed_value_inr) filter (where stage in ('prospecting','contacted','proposal_sent','negotiating')),0) open_inr from opp_state(cutoff) group by owner_name order by 3 desc) x),
 'industries', (select json_agg(x) from (select b.industry, count(*) opportunities, count(*) filter (where o.stage='partner_confirmed') confirmed, coalesce(sum(o.confirmed_value_inr),0) confirmed_inr from opp_state(cutoff) o join brands b on b.brand_id=o.brand_id group by b.industry order by 4 desc) x),
 'trend', (select json_agg(x order by x.week_end) from (select d::date week_end, (select count(*) from opp_state(as_of_cutoff(d::date)) where stage='partner_confirmed') confirmed, (select coalesce(sum(confirmed_value_inr),0) from opp_state(as_of_cutoff(d::date)) where stage='partner_confirmed') confirmed_inr from generate_series(hs::timestamp, he::timestamp, interval '7 day') d) x),
 'tasks', (select json_build_object('open', count(*) filter (where status<>'done'), 'overdue', count(*) filter (where status<>'done' and due_date<current_date), 'done', count(*) filter (where status='done')) from tasks)
) into r;
return r; end $function$
;

CREATE OR REPLACE FUNCTION public.get_app_secret(n text)
 RETURNS text
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'private'
AS $function$ select value from private.app_secrets where name = n $function$
;

CREATE OR REPLACE FUNCTION public.opp_state(cutoff timestamp with time zone DEFAULT now())
 RETURNS TABLE(opportunity_id text, opportunity_name text, brand_id text, brand_name text, stage text, proposed_value_inr bigint, confirmed_value_inr bigint, owner_name text, effective_at timestamp with time zone, sponsor_campaign_id text, originating_campaign_name text, support_type text, opp_created_at timestamp with time zone)
 LANGUAGE sql
 STABLE
AS $function$
  select distinct on (h.opportunity_id) h.opportunity_id, h.opportunity_name, h.brand_id, h.brand_name, h.stage, h.proposed_value_inr, h.confirmed_value_inr, h.owner_name, h.effective_at,
         o.sponsor_campaign_id, o.originating_campaign_name, o.support_type, o.created_at
  from opportunity_history h join partner_opportunities o using (opportunity_id)
  where h.effective_at <= cutoff and o.created_at <= cutoff
  order by h.opportunity_id, h.effective_at desc, h.history_id desc $function$
;

CREATE OR REPLACE FUNCTION public.qual_state(cutoff timestamp with time zone DEFAULT now())
 RETURNS TABLE(brand_id text, brand_name text, qualification_status text, reason text, sponsor_campaign_id text, source_campaign_name text, effective_at timestamp with time zone)
 LANGUAGE sql
 STABLE
AS $function$
  select distinct on (q.brand_id) q.brand_id, q.brand_name, q.qualification_status, q.reason, q.sponsor_campaign_id, q.source_campaign_name, q.effective_at
  from brand_qualification q where q.effective_at <= cutoff
  order by q.brand_id, q.effective_at desc, q.history_id desc $function$
;

CREATE OR REPLACE FUNCTION public.run_readonly_sql(q text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '8s'
AS $function$
declare r json;
begin
  if q ~* '^\s*(select|with)\s' is not true then raise exception 'Only a single SELECT/WITH query is allowed'; end if;
  if position(';' in rtrim(q, '; ')) > 0 then raise exception 'Only one statement allowed'; end if;
  execute format('select coalesce(json_agg(t), ''[]''::json) from (select * from (%s) s limit 300) t', rtrim(q, '; ')) into r;
  return r;
end $function$
;

create or replace view public.v_brand_qualification_current as  SELECT brand_id,
    brand_name,
    qualification_status,
    reason,
    sponsor_campaign_id,
    source_campaign_name,
    effective_at
   FROM qual_state(now()) qual_state(brand_id, brand_name, qualification_status, reason, sponsor_campaign_id, source_campaign_name, effective_at);
create or replace view public.v_opportunities_current as  SELECT opportunity_id,
    opportunity_name,
    brand_id,
    brand_name,
    stage,
    proposed_value_inr,
    confirmed_value_inr,
    owner_name,
    effective_at,
    sponsor_campaign_id,
    originating_campaign_name,
    support_type,
    opp_created_at
   FROM opp_state(now()) opp_state(opportunity_id, opportunity_name, brand_id, brand_name, stage, proposed_value_inr, confirmed_value_inr, owner_name, effective_at, sponsor_campaign_id, originating_campaign_name, support_type, opp_created_at);

insert into public.stage_probability values ('prospecting',0.43,'2025 history: 25 of 58 opportunities that reached prospecting were confirmed'), ('contacted',0.48,'25 of 52 that reached contacted were confirmed'), ('proposal_sent',0.54,'25 of 46 that reached proposal_sent were confirmed'), ('negotiating',0.64,'25 of 39 that reached negotiating were confirmed'), ('partner_confirmed',1,'confirmed'), ('lost',0,'closed'), ('withdrawn',0,'closed');
insert into public.targets values ('2025-01-15 03:30:00+00',40,20,'Sponsor launch plan',1800000,t), ('2025-03-15 03:30:00+00',55,28,'Sponsor revised plan',2600000,t);
insert into public.team values ('T01','Riya Kapoor'), ('T02','Kabir Shah'), ('T03','Meera Iyer'), ('T04','Arjun Verma'), ('T05','Nisha Rao');
insert into public.event_info values ('CampusFest 2025','2025-01-15','2025-04-20','2025-04-12 04:30:00+00','2025-04-13 14:30:00+00','Asia/Kolkata','INR',t);
insert into public.sponsor_campaigns (sponsor_campaign_id,campaign_name,channel,objective,audience,owner_id,owner_name,planned_start_at,planned_end_at,created_at,budget_inr) values ('SC01','Brand Discovery Email','email','Start conversations with relevant consumer brands','Uncontacted consumer-brand marketing teams','T02','Kabir Shah','2025-01-20 03:30:00+00','2025-04-10 12:30:00+00','2025-01-15 02:30:00+00',60000), ('SC02','Warm Partner Introductions','introduction','Convert trusted introductions into qualified sponsor conversations','Brands introduced by alumni and existing partners','T01','Riya Kapoor','2025-01-20 03:30:00+00','2025-04-10 12:30:00+00','2025-01-15 02:30:00+00',25000), ('SC03','Brand Leader LinkedIn','linkedin','Reach partnership decision makers and validate interest','Marketing and partnerships leaders','T01','Riya Kapoor','2025-01-20 03:30:00+00','2025-04-10 12:30:00+00','2025-01-15 02:30:00+00',80000), ('SC04','Partner Interest Form','web_inbound','Qualify inbound sponsorship requests','Brands submitting the festival partner form','T02','Kabir Shah','2025-01-20 03:30:00+00','2025-04-10 12:30:00+00','2025-01-15 02:30:00+00',30000), ('SC05','Creator Network Referrals','introduction','Find relevant brands through creator relationships','Brands referred by creators and community partners','T05','Nisha Rao','2025-01-20 03:30:00+00','2025-04-10 12:30:00+00','2025-01-15 02:30:00+00',50000), ('SC06','Past Conversation Revival','email','Restart dormant sponsor conversations','Previously researched brands without a current response','T02','Kabir Shah','2025-01-20 03:30:00+00','2025-04-10 12:30:00+00','2025-01-15 02:30:00+00',15000);
insert into public.initiatives (initiative_id,rank,name,concept,owner_name,budget_inr,target_signed_inr,target_deals,target_prospects,leading_kpi,scale_rule,change_rule,stop_rule,status,decision,linked_campaign_id) values ('I1',1,'Past-sponsor renewal + upsell','Re-pitch all 24 confirmed 2025 partners in weeks 1-3 with a post-fest value report and a 10% early-bird if signed 8+ weeks out; offer one tier up.','Riya Kapoor',40000,987360,9.0,24,'Renewal meetings booked within 14 days of outreach (target >=60%)','>=50% of renewal meetings reach proposal by week 3 -> add upsell tier + title-sponsor pitch','<35% meetings booked by day 14 -> escalate to faculty/convenor call, rewrite value report','<3 renewals signed by week 6 -> move owner time to warm intros','active','double down','SC02'), ('I2',2,'Alumni & incubator warm intros','Referral bounty (Rs 5k per signed intro) for alumni, faculty and Bengaluru incubators; each introducer gets a 3-brand ask list.','Riya Kapoor',70000,1309000,13.1,40,'Intros received per week (target >=4 by week 3); intro->meeting >=75%','>=4 intros/week and >=45% proposal->signed -> raise bounty, add a second owner','<2 intros/week at week 3 -> switch to named-brand asks and alumni AMA','<8 intros by week 5 -> cap and shift budget to creator bundles','active','double down','SC02'), ('I3',3,'Creator co-sponsor bundles','Creators who perform/host at the fest bring brands they already work with; package = stage slot + creator content + fest reach.','Nisha Rao',100000,867797,10.2,45,'Referred brands per week (target >=3); referral->meeting >=70%','opportunity win rate >=50% and cost per deal <=Rs 10k -> sign 3 more creators','cost per deal >Rs 15k -> shift from paid creator fees to revenue share','<5 referred brands by week 4 -> stop paid creator fees','active','scale','SC05'), ('I4',4,'Bengaluru startup inbound packages','Category-exclusive packages (Rs 50k-1.5L) on a partner page, promoted at 2 Bengaluru startup meetups and founder LinkedIn posts.','Kabir Shah',60000,590625,8.4,50,'Partner-form submissions per week (target >=5); submission->qualified >=40%','cost per qualified lead <Rs 2,000 and >=40% qualified -> add a third meetup','<25% qualified -> add budget/category questions to the form','<15 submissions by week 5 -> stop meetup spend, keep page live','active','scale','SC04'), ('I5',5,'AI-personalised LinkedIn (test)','Capped 40-brand test: AI drafts messages from each brand''s recent campaigns, sent to partnerships heads only.','Kabir Shah',25000,108000,1.1,120,'Positive reply rate on first 40 sends (target >=10%)','>=10% positive and >=2 proposals from first 40 -> expand to 160 brands','5-10% positive -> rewrite hook, test a second 40','<5% positive after 40 sends -> stop; 2025 cold channels hold 0 of 33 opportunities as confirmed','planned','test only','SC03');


-- ---------- security ----------
-- Secrets live in a private schema (not exposed by the API); only the service role can read them.
create schema if not exists private;
create table if not exists private.app_secrets (name text primary key, value text not null);
-- insert into private.app_secrets values ('GEMINI_API_KEY','<your key>'), ('SEED_TOKEN','<random>'),
--   ('GEMINI_MODELS','gemini-3-flash-preview,gemini-3.5-flash-lite,gemini-3.8-flash,gemini-3.5-flash');
revoke all on function public.get_app_secret(text) from public, anon, authenticated;
grant execute on function public.get_app_secret(text) to service_role;

-- AI analyst SQL runs as a SELECT-only role, single statement, 8s timeout, 300-row cap.
do $$ begin create role analyst_ro nologin; exception when duplicate_object then null; end $$;
grant analyst_ro to postgres;
grant usage, create on schema public to analyst_ro;
grant select on all tables in schema public to analyst_ro;
alter default privileges in schema public grant select on tables to analyst_ro;
alter function public.run_readonly_sql(text) owner to analyst_ro;
revoke create on schema public from analyst_ro;
revoke all on function public.run_readonly_sql(text) from public, anon, authenticated;
grant execute on function public.run_readonly_sql(text) to service_role;

-- RLS on every table, no policies: the browser never talks to the DB directly; the edge function uses the service role.
do $$ declare t text; begin for t in select tablename from pg_tables where schemaname='public' loop execute format('alter table public.%I enable row level security', t); end loop; end $$;

-- Starter tasks
insert into public.tasks (title,owner_name,due_date,status,priority,initiative_id,sponsor_campaign_id,notes) values
('Draft post-fest value report for 2025 partners','Riya Kapoor',current_date+5,'in_progress','high','I1','SC02','Footfall, reach, activation photos per sponsor'),
('Publish alumni referral bounty form','Riya Kapoor',current_date+3,'todo','high','I2','SC02',null),
('Shortlist 6 creators for co-sponsor bundles','Nisha Rao',current_date+7,'todo','medium','I3','SC05',null),
('Pause Brand Discovery Email sends','Kabir Shah',current_date-1,'todo','medium',null,'SC01','0 confirmed from 11 opportunities, 7 opt-outs');
