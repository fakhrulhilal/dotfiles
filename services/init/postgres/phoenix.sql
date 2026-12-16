-- Phoenix (LLM tracing UI) user and database; idempotent, safe to re-run
SELECT 'CREATE ROLE phoenix LOGIN PASSWORD ''phoenix'''
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'phoenix') \gexec

SELECT 'CREATE DATABASE phoenix OWNER phoenix'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'phoenix') \gexec
