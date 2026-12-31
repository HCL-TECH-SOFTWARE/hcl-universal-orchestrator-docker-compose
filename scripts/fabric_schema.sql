-- Agentic Fabric databases and roles. Idempotent: safe to run on every `up`.
-- Executed by the fabric-db-init container as the PG admin (psql >= 15 for \getenv).
-- Passwords come from the environment via \getenv, never from this file, and ALTER ROLE
-- re-applies them so a rotated secret converges on the next run.
-- The Agentic Builder database (`agentic`) and the RAG database are NOT touched here.
\set ON_ERROR_STOP on

-- ---- policy-manager ----
\getenv pw FABRIC_POLICY_MANAGER_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'policy-manager', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'policy-manager') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'policy-manager', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'policy-manager', 'policy-manager') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'policy-manager') \gexec
\connect "policy-manager"
REVOKE ALL ON DATABASE "policy-manager" FROM PUBLIC;
GRANT CONNECT ON DATABASE "policy-manager" TO "policy-manager";
GRANT USAGE, CREATE ON SCHEMA public TO "policy-manager";
\connect postgres

-- ---- mem0 ----
\getenv pw FABRIC_MEMORY_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'mem0', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'mem0') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'mem0', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'mem0', 'mem0') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'mem0') \gexec
\connect "mem0"
REVOKE ALL ON DATABASE "mem0" FROM PUBLIC;
GRANT CONNECT ON DATABASE "mem0" TO "mem0";
GRANT USAGE, CREATE ON SCHEMA public TO "mem0";
CREATE EXTENSION IF NOT EXISTS vector;
\connect postgres

-- ---- guardrails ----
\getenv pw FABRIC_GUARDRAILS_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'guardrails', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'guardrails') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'guardrails', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'guardrails', 'guardrails') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'guardrails') \gexec
\connect "guardrails"
REVOKE ALL ON DATABASE "guardrails" FROM PUBLIC;
GRANT CONNECT ON DATABASE "guardrails" TO "guardrails";
GRANT USAGE, CREATE ON SCHEMA public TO "guardrails";
\connect postgres

-- ---- eval ----
\getenv pw FABRIC_EVAL_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'eval', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'eval') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'eval', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'eval', 'eval') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'eval') \gexec
\connect "eval"
REVOKE ALL ON DATABASE "eval" FROM PUBLIC;
GRANT CONNECT ON DATABASE "eval" TO "eval";
GRANT USAGE, CREATE ON SCHEMA public TO "eval";
\connect postgres

-- ---- audit ----
\getenv pw FABRIC_AUDIT_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'audit', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'audit') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'audit', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'audit', 'audit') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'audit') \gexec
\connect "audit"
REVOKE ALL ON DATABASE "audit" FROM PUBLIC;
GRANT CONNECT ON DATABASE "audit" TO "audit";
GRANT USAGE, CREATE ON SCHEMA public TO "audit";
-- Audit table (same shape as the Helm chart audit provisioning); created as the owner role.
SET ROLE "audit";
CREATE SCHEMA IF NOT EXISTS audit_t_default_tenant_37a8;
CREATE TABLE IF NOT EXISTS audit_t_default_tenant_37a8.audit_events (
    event_id        UUID        NOT NULL,
    schema_version  INTEGER     NOT NULL,
    ts              TIMESTAMPTZ NOT NULL,
    service         TEXT        NOT NULL,
    actor           TEXT,
    tenant_id       TEXT        NOT NULL,
    action          TEXT        NOT NULL,
    resource        TEXT,
    decision        TEXT        NOT NULL,
    reason          TEXT,
    request_id      TEXT,
    parent_event_id UUID,
    agent_chain     JSONB
);
CREATE INDEX IF NOT EXISTS audit_events_tenant_ts_idx ON audit_t_default_tenant_37a8.audit_events (tenant_id, ts);
CREATE INDEX IF NOT EXISTS audit_events_action_ts_idx ON audit_t_default_tenant_37a8.audit_events (action, ts);
RESET ROLE;
\connect postgres

-- ---- langfuse ----
\getenv pw FABRIC_LANGFUSE_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'langfuse', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'langfuse') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'langfuse', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'langfuse', 'langfuse') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'langfuse') \gexec
\connect "langfuse"
REVOKE ALL ON DATABASE "langfuse" FROM PUBLIC;
GRANT CONNECT ON DATABASE "langfuse" TO "langfuse";
GRANT USAGE, CREATE ON SCHEMA public TO "langfuse";
\connect postgres

-- ---- litellm ----
\getenv pw FABRIC_LITELLM_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'litellm', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'litellm') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'litellm', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'litellm', 'litellm') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'litellm') \gexec
\connect "litellm"
REVOKE ALL ON DATABASE "litellm" FROM PUBLIC;
GRANT CONNECT ON DATABASE "litellm" TO "litellm";
GRANT USAGE, CREATE ON SCHEMA public TO "litellm";
\connect postgres

-- ---- agntcy ----
\getenv pw FABRIC_AGNTCY_PGPASSWORD
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', 'agntcy', :'pw') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'agntcy') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', 'agntcy', :'pw') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', 'agntcy', 'agntcy') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'agntcy') \gexec
\connect "agntcy"
REVOKE ALL ON DATABASE "agntcy" FROM PUBLIC;
GRANT CONNECT ON DATABASE "agntcy" TO "agntcy";
GRANT USAGE, CREATE ON SCHEMA public TO "agntcy";
\connect postgres
