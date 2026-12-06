-- =============================================================
--  YAPAY ZEKÂ MODÜLÜNÜ TAMAMEN KALDIRIR
--  Çalıştırırsan tüm anahtarlar, ayarlar ve günlük silinir.
--  Geri alınamaz. İstemiyorsan bu dosyayı çalıştırma; arayüz zaten kaldırıldı.
-- =============================================================

drop trigger if exists messages_ai_auto_reply on public.messages;

drop function if exists public.ai_auto_reply_on_message() cascade;
drop function if exists public.ai_action(text, text, jsonb) cascade;
drop function if exists public.ai_action_core(text, text, jsonb) cascade;
drop function if exists public.ai_agent_create(text, text[], integer, integer, numeric, numeric) cascade;
drop function if exists public.ai_agent_list() cascade;
drop function if exists public.ai_agent_revoke(uuid) cascade;
drop function if exists public.ai_autoreply_get() cascade;
drop function if exists public.ai_autoreply_set(boolean, text, integer) cascade;
drop function if exists public.ai_autoreply_set(boolean, text, integer, uuid, boolean) cascade;
drop function if exists public.ai_audit_list(integer) cascade;
drop function if exists public.ai_audit_undo(uuid) cascade;
drop function if exists public.ai_scope_list() cascade;
drop function if exists public.ai_token_hash(text) cascade;

drop table if exists public.ai_audit cascade;
drop table if exists public.ai_auto_reply cascade;
drop table if exists public.ai_agents cascade;
