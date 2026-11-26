-- VIGIL production schema (PostgreSQL 16)
-- Canonical target for the initial Alembic migration.
-- Conventions:
--   * uuid primary keys (gen_random_uuid)
--   * timestamptz everywhere, UTC
--   * tenant-scoped tables carry tenant_id and enforce RLS
--   * no plaintext secrets, message bodies in audit, PINs, or private keys
--   * money amounts are numeric(20,8); fiat/crypto currency is ISO-4217 or asset symbol

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Tenancy and identity
-- ---------------------------------------------------------------------------

create table tenants (
  id              uuid primary key default gen_random_uuid(),
  name            text not null,
  slug            text not null unique,
  plan_key        text not null default 'free',
  status          text not null default 'active'
                    check (status in ('active','suspended','deleted')),
  settings        jsonb not null default '{}'::jsonb,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create table users (
  id              uuid primary key default gen_random_uuid(),
  email           text not null,
  password_hash   text,
  display_name    text not null default '',
  status          text not null default 'active'
                    check (status in ('active','disabled','deleted')),
  locale          text not null default 'en',
  timezone        text not null default 'UTC',
  last_login_at   timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create unique index users_email_lower_uidx on users (lower(email));

create table memberships (
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  role            text not null default 'member'
                    check (role in ('owner','admin','member','viewer')),
  created_at      timestamptz not null default now(),
  primary key (tenant_id, user_id)
);

create table sessions (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references tenants(id) on delete cascade,
  user_id               uuid not null references users(id) on delete cascade,
  refresh_token_hash    text not null unique,
  family_id             uuid not null default gen_random_uuid(),
  ip                    inet,
  user_agent            text,
  created_at            timestamptz not null default now(),
  expires_at            timestamptz not null,
  rotated_at            timestamptz,
  revoked_at            timestamptz
);
create index sessions_user_idx on sessions (user_id, expires_at desc);

create table devices (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references tenants(id) on delete cascade,
  user_id               uuid not null references users(id) on delete cascade,
  name                  text not null default 'Android',
  platform              text not null default 'android',
  model                 text,
  os_version            text,
  app_version           text,
  public_key            text,
  pairing_code_hash     text,
  pairing_expires_at    timestamptz,
  status                text not null default 'pending'
                          check (status in ('pending','active','revoked','lost')),
  last_seen_at          timestamptz,
  created_at            timestamptz not null default now()
);
create index devices_tenant_idx on devices (tenant_id, status);

create table device_tokens (
  id              uuid primary key default gen_random_uuid(),
  device_id       uuid not null references devices(id) on delete cascade,
  tenant_id       uuid not null references tenants(id) on delete cascade,
  token_hash      text not null unique,
  scopes          text[] not null default array['voice','feed','agent'],
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null,
  revoked_at      timestamptz
);

create table api_keys (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  name            text not null,
  prefix          text not null,
  key_hash        text not null unique,
  scopes          text[] not null default '{}',
  last_used_at    timestamptz,
  created_at      timestamptz not null default now(),
  revoked_at      timestamptz
);

-- ---------------------------------------------------------------------------
-- Billing
-- ---------------------------------------------------------------------------

create table plans (
  key                   text primary key,
  name                  text not null,
  price_cents           integer not null default 0,
  currency              text not null default 'USD',
  entitlements          jsonb not null default '{}'::jsonb,
  active                boolean not null default true
);

create table subscriptions (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references tenants(id) on delete cascade,
  plan_key              text not null references plans(key),
  status                text not null default 'inactive'
                          check (status in ('inactive','trialing','active','past_due','cancelled')),
  provider              text,
  provider_ref          text,
  period_start          timestamptz,
  period_end            timestamptz,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);
create index subscriptions_tenant_idx on subscriptions (tenant_id, status);

create table usage_events (
  id              bigserial primary key,
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid references users(id) on delete set null,
  meter           text not null,
  quantity        numeric(20,4) not null,
  occurred_at     timestamptz not null default now(),
  meta            jsonb not null default '{}'::jsonb
);
create index usage_events_tenant_meter_idx on usage_events (tenant_id, meter, occurred_at desc);

-- ---------------------------------------------------------------------------
-- Connectors
-- ---------------------------------------------------------------------------

create table connector_definitions (
  id              uuid primary key default gen_random_uuid(),
  key             text not null unique,
  name            text not null,
  kind            text not null
                    check (kind in ('first_party','http','openapi','mcp','crypto')),
  version         text not null default '1.0.0',
  manifest        jsonb not null,
  status          text not null default 'draft'
                    check (status in ('draft','reviewed','active','deprecated')),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create table connector_instances (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references tenants(id) on delete cascade,
  user_id               uuid not null references users(id) on delete cascade,
  definition_id         uuid not null references connector_definitions(id),
  name                  text not null,
  config                jsonb not null default '{}'::jsonb,
  status                text not null default 'draft'
                          check (status in ('draft','testing','active','paused','revoked')),
  health                text not null default 'unknown'
                          check (health in ('unknown','ok','degraded','auth_failed','rate_limited','revoked')),
  health_reason         text,
  last_sync_at          timestamptz,
  last_error_at         timestamptz,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);
create index connector_instances_tenant_idx on connector_instances (tenant_id, status);
create index connector_instances_due_idx on connector_instances (status, last_sync_at);

create table connector_credentials (
  id              uuid primary key default gen_random_uuid(),
  instance_id     uuid not null references connector_instances(id) on delete cascade,
  tenant_id       uuid not null references tenants(id) on delete cascade,
  key             text not null,
  ciphertext      bytea not null,
  nonce           bytea not null,
  key_version     integer not null default 1,
  created_at      timestamptz not null default now(),
  rotated_at      timestamptz,
  unique (instance_id, key)
);

create table connector_events (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references tenants(id) on delete cascade,
  instance_id       uuid not null references connector_instances(id) on delete cascade,
  external_id       text,
  idempotency_key   text not null,
  kind              text not null default 'message',
  payload           jsonb not null,
  received_at       timestamptz not null default now(),
  processed_at      timestamptz,
  error             text,
  unique (instance_id, idempotency_key)
);
create index connector_events_pending_idx on connector_events (tenant_id, processed_at)
  where processed_at is null;

create table webhook_endpoints (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references tenants(id) on delete cascade,
  instance_id         uuid references connector_instances(id) on delete cascade,
  path_token          text not null unique,
  secret_ciphertext   bytea,
  secret_nonce        bytea,
  status              text not null default 'active'
                        check (status in ('active','paused','revoked')),
  created_at          timestamptz not null default now()
);

create table webhook_deliveries (
  id              uuid primary key default gen_random_uuid(),
  endpoint_id     uuid not null references webhook_endpoints(id) on delete cascade,
  tenant_id       uuid not null references tenants(id) on delete cascade,
  body_sha256     text not null,
  headers         jsonb not null default '{}'::jsonb,
  status          text not null default 'received'
                    check (status in ('received','verified','rejected','processed','failed')),
  reason          text,
  received_at     timestamptz not null default now(),
  processed_at    timestamptz,
  unique (endpoint_id, body_sha256)
);

-- ---------------------------------------------------------------------------
-- Monitoring, messages, classification
-- ---------------------------------------------------------------------------

create table monitor_targets (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references tenants(id) on delete cascade,
  user_id               uuid not null references users(id) on delete cascade,
  instance_id           uuid references connector_instances(id) on delete set null,
  external_ref          text not null,
  label                 text not null default '',
  config                jsonb not null default '{}'::jsonb,
  enabled               boolean not null default true,
  created_at            timestamptz not null default now(),
  unique (tenant_id, external_ref, instance_id)
);

create table groups (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  platform        text not null,
  external_id     text not null,
  name            text not null default '',
  reply_enabled   boolean not null default false,
  reply_threshold integer not null default 7 check (reply_threshold between 0 and 10),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (tenant_id, platform, external_id)
);

-- For millions of messages, convert to range partitioning by received_at:
--   create table messages (...) partition by range (received_at);
-- documented in 02-DATA-MODEL.md; the unpartitioned form is the initial migration.
create table messages (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  group_id        uuid references groups(id) on delete set null,
  instance_id     uuid references connector_instances(id) on delete set null,
  source          text not null,
  external_id     text,
  sender          text not null default '',
  text            text not null,
  received_at     timestamptz not null,
  importance      smallint check (importance between 0 and 10),
  score_reason    text,
  scored_by       text,
  dedupe_key      text not null,
  raw_event_id    uuid references connector_events(id) on delete set null,
  created_at      timestamptz not null default now(),
  unique (tenant_id, dedupe_key)
);
create index messages_tenant_time_idx on messages (tenant_id, received_at desc);
create index messages_group_time_idx on messages (group_id, received_at desc);
create index messages_importance_idx on messages (tenant_id, importance desc, received_at desc);
create index messages_search_idx on messages using gin (to_tsvector('simple', text));

create table message_scores (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  message_id      uuid not null references messages(id) on delete cascade,
  model           text not null,
  score           smallint not null check (score between 0 and 10),
  reasons         jsonb not null default '[]'::jsonb,
  created_at      timestamptz not null default now()
);
create index message_scores_message_idx on message_scores (message_id, created_at desc);

create table rules (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  name            text not null,
  enabled         boolean not null default true,
  priority        integer not null default 100,
  condition       jsonb not null,
  action          jsonb not null default '{}'::jsonb,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index rules_tenant_enabled_idx on rules (tenant_id, enabled, priority);

create table alerts (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references tenants(id) on delete cascade,
  user_id           uuid not null references users(id) on delete cascade,
  message_id        uuid references messages(id) on delete set null,
  rule_id           uuid references rules(id) on delete set null,
  kind              text not null default 'message'
                      check (kind in ('message','digest','agent','ramp','system')),
  score             smallint check (score between 0 and 10),
  title             text not null default '',
  body              text not null default '',
  status            text not null default 'pending'
                      check (status in ('pending','delivered','acknowledged','snoozed','failed')),
  quiet_hours_hold  boolean not null default false,
  created_at        timestamptz not null default now(),
  acknowledged_at   timestamptz
);
create index alerts_user_time_idx on alerts (user_id, created_at desc);
create index alerts_pending_idx on alerts (tenant_id, status) where status = 'pending';

create table alert_deliveries (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  alert_id        uuid not null references alerts(id) on delete cascade,
  channel         text not null check (channel in ('push','ws','tts','email')),
  device_id       uuid references devices(id) on delete set null,
  status          text not null default 'queued'
                    check (status in ('queued','sent','failed','skipped')),
  error           text,
  attempts        integer not null default 0,
  sent_at         timestamptz,
  unique (alert_id, channel, device_id)
);

create table digests (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  period_start    timestamptz not null,
  period_end      timestamptz not null,
  summary         text not null default '',
  stats           jsonb not null default '{}'::jsonb,
  created_at      timestamptz not null default now(),
  unique (user_id, period_start)
);

-- ---------------------------------------------------------------------------
-- Contacts and voice
-- ---------------------------------------------------------------------------

create table contacts (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  display_name    text not null,
  phone_e164      text,
  email           text,
  source          text not null default 'device',
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index contacts_user_name_idx on contacts (user_id, lower(display_name));

create table contact_aliases (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  contact_id      uuid not null references contacts(id) on delete cascade,
  alias           text not null,
  normalized      text not null,
  weight          real not null default 1.0,
  unique (contact_id, normalized)
);
create index contact_aliases_lookup_idx on contact_aliases (tenant_id, normalized);

create table voice_sessions (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  device_id       uuid references devices(id) on delete set null,
  mode            text not null default 'manual' check (mode in ('manual','wake')),
  started_at      timestamptz not null default now(),
  ended_at        timestamptz,
  end_reason      text
);

create table voice_turns (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  session_id      uuid not null references voice_sessions(id) on delete cascade,
  transcript      text not null,
  normalized      text not null default '',
  tier            text check (tier in ('t0','t1','t2','t3','none')),
  intent          text,
  confidence      real,
  latency_ms      integer,
  outcome         text,
  created_at      timestamptz not null default now()
);
create index voice_turns_session_idx on voice_turns (session_id, created_at);

create table tool_invocations (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references tenants(id) on delete cascade,
  user_id           uuid not null references users(id) on delete cascade,
  device_id         uuid references devices(id) on delete set null,
  turn_id           uuid references voice_turns(id) on delete set null,
  tool              text not null,
  args              jsonb not null default '{}'::jsonb,
  confirmation_id   uuid,
  status            text not null default 'pending'
                      check (status in ('pending','awaiting_confirmation','running','succeeded','failed','cancelled')),
  result            jsonb,
  error_code        text,
  started_at        timestamptz not null default now(),
  ended_at          timestamptz
);
create index tool_invocations_user_time_idx on tool_invocations (tenant_id, user_id, started_at desc);

-- ---------------------------------------------------------------------------
-- Closed-app agent
-- ---------------------------------------------------------------------------

create table agent_sessions (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references tenants(id) on delete cascade,
  user_id           uuid not null references users(id) on delete cascade,
  device_id         uuid references devices(id) on delete set null,
  app_package       text not null,
  goal              text not null,
  skill_key         text,
  slots             jsonb not null default '{}'::jsonb,
  status            text not null default 'active'
                      check (status in ('active','awaiting_confirmation','succeeded','failed','cancelled','expired')),
  step_count        integer not null default 0,
  max_steps         integer not null default 20,
  started_at        timestamptz not null default now(),
  ended_at          timestamptz,
  error_code        text
);
create index agent_sessions_user_time_idx on agent_sessions (tenant_id, user_id, started_at desc);

create table agent_steps (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  session_id      uuid not null references agent_sessions(id) on delete cascade,
  step_index      integer not null,
  observation     jsonb not null default '{}'::jsonb,
  action          jsonb,
  status          text not null default 'observed'
                    check (status in ('observed','planned','executed','verified','failed','blocked')),
  error           text,
  created_at      timestamptz not null default now(),
  unique (session_id, step_index)
);

create table agent_artifacts (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  session_id      uuid not null references agent_sessions(id) on delete cascade,
  kind            text not null check (kind in ('screenshot','tree','ocr','log')),
  storage_key     text not null,
  sha256          text not null,
  redacted        boolean not null default true,
  expires_at      timestamptz not null,
  created_at      timestamptz not null default now()
);

create table confirmations (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  device_id       uuid references devices(id) on delete set null,
  subject_type    text not null check (subject_type in ('tool','agent','ramp','message_send')),
  subject_id      uuid not null,
  prompt          text not null,
  details         jsonb not null default '{}'::jsonb,
  method          text not null default 'screen_tap' check (method in ('screen_tap','spoken_phrase','both')),
  status          text not null default 'pending'
                    check (status in ('pending','approved','rejected','expired')),
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null,
  decided_at      timestamptz
);
create index confirmations_pending_idx on confirmations (tenant_id, status, created_at)
  where status = 'pending';

alter table tool_invocations
  add constraint tool_invocations_confirmation_fk
  foreign key (confirmation_id) references confirmations(id) on delete set null;

-- ---------------------------------------------------------------------------
-- Crypto: partner exchange links, orders and fiat ramp (non-custodial)
-- ---------------------------------------------------------------------------

create table exchange_links (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references tenants(id) on delete cascade,
  user_id               uuid not null references users(id) on delete cascade,
  provider              text not null,
  external_account_ref  text,
  kyc_status            text not null default 'unknown'
                          check (kyc_status in ('unknown','pending','approved','rejected','expired')),
  scopes                text[] not null default '{}',
  token_ciphertext      bytea,
  token_nonce           bytea,
  token_key_version     integer not null default 1,
  token_expires_at      timestamptz,
  status                text not null default 'active'
                          check (status in ('active','restricted','revoked')),
  linked_at             timestamptz,
  last_sync_at          timestamptz,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  unique (tenant_id, user_id, provider)
);

create table exchange_orders (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references tenants(id) on delete cascade,
  user_id             uuid not null references users(id) on delete cascade,
  link_id             uuid not null references exchange_links(id) on delete cascade,
  provider            text not null,
  client_order_id     text not null,
  provider_order_id   text,
  side                text not null check (side in ('buy','sell','swap','deposit','withdraw')),
  order_type          text not null default 'market' check (order_type in ('market','limit')),
  base_asset          text not null,
  quote_asset         text,
  base_amount         numeric(20,8),
  quote_amount        numeric(20,8),
  limit_price         numeric(20,8),
  destination_type    text check (destination_type in ('bank','wallet','internal')),
  destination_ref     text,
  status              text not null default 'quoted'
                        check (status in ('quoted','awaiting_confirmation','submitted','open','partially_filled','filled','cancelled','failed')),
  quote               jsonb not null default '{}'::jsonb,
  fees                jsonb not null default '{}'::jsonb,
  confirmation_id     uuid references confirmations(id) on delete set null,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  unique (tenant_id, client_order_id),
  unique (provider, provider_order_id)
);
create index exchange_orders_user_time_idx on exchange_orders (tenant_id, user_id, created_at desc);
create index exchange_orders_open_idx on exchange_orders (provider, status)
  where status in ('submitted','open','partially_filled');

create table exchange_events (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references tenants(id) on delete cascade,
  order_id            uuid references exchange_orders(id) on delete cascade,
  provider            text not null,
  provider_event_id   text not null,
  kind                text not null,
  payload             jsonb not null default '{}'::jsonb,
  received_at         timestamptz not null default now(),
  unique (provider, provider_event_id)
);

create table wallet_addresses (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  chain           text not null,
  address         text not null,
  label           text not null default '',
  allowlisted     boolean not null default false,
  verified_at     timestamptz,
  first_used_at   timestamptz,
  created_at      timestamptz not null default now()
);

create unique index if not exists wallet_addresses_tenant_chain_address_key
  on wallet_addresses (tenant_id, chain, lower(address));

create table ramp_orders (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references tenants(id) on delete cascade,
  user_id             uuid not null references users(id) on delete cascade,
  direction           text not null check (direction in ('on','off')),
  provider            text not null,
  provider_order_id   text,
  status              text not null default 'quoted'
                        check (status in ('quoted','awaiting_kyc','pending_payment','processing','completed','failed','cancelled','expired','refunded')),
  fiat_currency       text not null,
  fiat_amount         numeric(20,8) not null check (fiat_amount > 0),
  asset               text not null,
  asset_amount        numeric(20,8),
  chain               text,
  wallet_address      text,
  bank_ref            text,
  quote               jsonb not null default '{}'::jsonb,
  fees                jsonb not null default '{}'::jsonb,
  confirmation_id     uuid references confirmations(id) on delete set null,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  unique (provider, provider_order_id)
);
create index ramp_orders_user_time_idx on ramp_orders (tenant_id, user_id, created_at desc);
create index ramp_orders_open_idx on ramp_orders (provider, status)
  where status in ('awaiting_kyc','pending_payment','processing');

create table ramp_limits (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references tenants(id) on delete cascade,
  user_id           uuid references users(id) on delete cascade,
  direction         text not null check (direction in ('on','off')),
  fiat_currency     text not null,
  per_tx_max        numeric(20,8) not null,
  daily_max         numeric(20,8) not null,
  allowlisted_assets text[] not null default '{}',
  created_at        timestamptz not null default now(),
  unique (tenant_id, user_id, direction, fiat_currency)
);

create table ramp_events (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references tenants(id) on delete cascade,
  order_id            uuid references ramp_orders(id) on delete cascade,
  provider            text not null,
  provider_event_id   text not null,
  kind                text not null,
  payload             jsonb not null default '{}'::jsonb,
  received_at         timestamptz not null default now(),
  unique (provider, provider_event_id)
);

-- ---------------------------------------------------------------------------
-- Audit, vault, compatibility tables
-- ---------------------------------------------------------------------------

create table audit_events (
  id              bigserial primary key,
  tenant_id       uuid not null references tenants(id) on delete cascade,
  actor_type      text not null check (actor_type in ('user','device','system','provider')),
  actor_id        text,
  action          text not null,
  subject_type    text,
  subject_id      text,
  metadata        jsonb not null default '{}'::jsonb,
  prev_hash       text,
  hash            text not null,
  created_at      timestamptz not null default now()
);
create index audit_events_tenant_time_idx on audit_events (tenant_id, created_at desc);
create index audit_events_action_idx on audit_events (tenant_id, action, created_at desc);

create table vault_batches (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  batch_no        integer not null,
  merkle_root     text not null,
  network         text not null default 'testnet',
  contract_address text,
  tx_hash         text,
  status          text not null default 'pending'
                    check (status in ('pending','committed','failed')),
  created_at      timestamptz not null default now(),
  committed_at    timestamptz,
  unique (tenant_id, network, batch_no)
);

create table vault_leaves (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  batch_id        uuid not null references vault_batches(id) on delete cascade,
  message_id      uuid references messages(id) on delete set null,
  leaf_hash       text not null,
  proof           jsonb,
  unique (batch_id, leaf_hash)
);

create table expected_messages (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  label           text not null,
  expected_from   text,
  expected_within interval,
  created_at      timestamptz not null default now()
);

create table saved_urls (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  url             text not null,
  title           text,
  created_at      timestamptz not null default now()
);

create table call_messages (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references tenants(id) on delete cascade,
  user_id         uuid not null references users(id) on delete cascade,
  direction       text not null check (direction in ('in','out')),
  number          text,
  transcript      text,
  summary         text,
  created_at      timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------

create or replace function app_current_tenant() returns uuid
language sql stable as $$
  select nullif(current_setting('app.tenant_id', true), '')::uuid;
$$;

do $$
declare
  t text;
  scoped text[] := array[
    'memberships','sessions','devices','device_tokens','api_keys','subscriptions',
    'usage_events','connector_instances','connector_credentials','connector_events',
    'webhook_endpoints','webhook_deliveries','monitor_targets','groups','messages',
    'message_scores','rules','alerts','alert_deliveries','digests','contacts',
    'contact_aliases','voice_sessions','voice_turns','tool_invocations',
    'agent_sessions','agent_steps','agent_artifacts','confirmations',
    'exchange_links','exchange_orders','exchange_events','wallet_addresses',
    'ramp_orders','ramp_limits','ramp_events',
    'audit_events','vault_batches','vault_leaves','expected_messages','saved_urls',
    'call_messages'
  ];
begin
  foreach t in array scoped loop
    execute format('alter table %I enable row level security', t);
    execute format('alter table %I force row level security', t);
    execute format(
      'create policy tenant_isolation on %I using (tenant_id = app_current_tenant()) with check (tenant_id = app_current_tenant())',
      t
    );
  end loop;
end $$;

-- Memberships are keyed by tenant_id, so the generic policy above applies.
-- Users and plans are global; access is mediated by membership checks.

-- Append-only protection for audit and vault tables.
create or replace function reject_mutation() returns trigger
language plpgsql as $$
begin
  raise exception 'append-only table: % cannot be modified', tg_table_name;
end $$;

create trigger audit_events_append_only
  before update or delete on audit_events
  for each row execute function reject_mutation();

create trigger vault_batches_append_only
  before delete on vault_batches
  for each row execute function reject_mutation();

-- Seed plans (idempotent).
insert into plans (key, name, price_cents, currency, entitlements) values
  ('free',     'Free',          0,   'USD', '{"devices":1,"messages_per_day":500,"connectors":2}'),
  ('personal', 'Personal',   1900,   'USD', '{"devices":2,"messages_per_day":10000,"connectors":10,"agent":true}'),
  ('business', 'Business',   4900,   'USD', '{"devices":5,"messages_per_day":100000,"connectors":25,"agent":true,"auto_reply":true}'),
  ('pro',      'Pro',        9900,   'USD', '{"devices":10,"messages_per_day":1000000,"connectors":100,"agent":true,"auto_reply":true,"ramp":true}')
on conflict (key) do nothing;
