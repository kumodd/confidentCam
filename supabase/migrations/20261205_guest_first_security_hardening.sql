-- =============================================================================
-- ConfidentCam Guest-First Security & RLS Hardening Migration
-- Date: 2026-12-05
--
-- Fixes:
--   1. Restrict public.prompt_templates SELECT RLS strictly to admin_users
--      (Edge Functions read via service_role; proprietary prompts no longer
--      exposed to anon/regular authenticated callers).
--   2. Add missing UPDATE/DELETE RLS policies on public.daily_completions and
--      missing DELETE RLS policy on public.daily_scripts.
--   3. Tighten user-owned & admin RLS policies from {public} to {authenticated}
--      with explicit WITH CHECK clauses on UPDATE policies.
--   4. Create public.ai_rate_limits table + public.consume_ai_rate_limit RPC
--      (service_role only) for per-user rate limiting in generate-script.
--
-- Note: public.web_sessions policies are intentionally preserved for the
-- separate production Web Portal app's server-verified QR login flow.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. PUBLIC.PROMPT_TEMPLATES: Admin-only access (no public prompt leakage)
-- -----------------------------------------------------------------------------
ALTER TABLE public.prompt_templates ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public read prompt_templates" ON public.prompt_templates;
DROP POLICY IF EXISTS "Admins can read prompt_templates" ON public.prompt_templates;
DROP POLICY IF EXISTS "Admins can insert prompt_templates" ON public.prompt_templates;
DROP POLICY IF EXISTS "Admins can update prompt_templates" ON public.prompt_templates;
DROP POLICY IF EXISTS "Admins can delete prompt_templates" ON public.prompt_templates;

CREATE POLICY "Admins can read prompt_templates"
    ON public.prompt_templates
    FOR SELECT
    TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.admin_users
            WHERE admin_users.user_id = auth.uid()
        )
    );

CREATE POLICY "Admins can insert prompt_templates"
    ON public.prompt_templates
    FOR INSERT
    TO authenticated
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.admin_users
            WHERE admin_users.user_id = auth.uid()
        )
    );

CREATE POLICY "Admins can update prompt_templates"
    ON public.prompt_templates
    FOR UPDATE
    TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.admin_users
            WHERE admin_users.user_id = auth.uid()
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.admin_users
            WHERE admin_users.user_id = auth.uid()
        )
    );

CREATE POLICY "Admins can delete prompt_templates"
    ON public.prompt_templates
    FOR DELETE
    TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.admin_users
            WHERE admin_users.user_id = auth.uid()
        )
    );

-- -----------------------------------------------------------------------------
-- 2. PUBLIC.DAILY_COMPLETIONS: Add missing UPDATE & DELETE, scope to authenticated
-- -----------------------------------------------------------------------------
ALTER TABLE public.daily_completions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can read own completions" ON public.daily_completions;
DROP POLICY IF EXISTS "Users can insert own completions" ON public.daily_completions;
DROP POLICY IF EXISTS "Users can update own completions" ON public.daily_completions;
DROP POLICY IF EXISTS "Users can delete own completions" ON public.daily_completions;

CREATE POLICY "Users can read own completions"
    ON public.daily_completions
    FOR SELECT
    TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY "Users can insert own completions"
    ON public.daily_completions
    FOR INSERT
    TO authenticated
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update own completions"
    ON public.daily_completions
    FOR UPDATE
    TO authenticated
    USING (auth.uid() = user_id)
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can delete own completions"
    ON public.daily_completions
    FOR DELETE
    TO authenticated
    USING (auth.uid() = user_id);

-- -----------------------------------------------------------------------------
-- 3. PUBLIC.DAILY_SCRIPTS: Add missing DELETE, scope to authenticated
-- -----------------------------------------------------------------------------
ALTER TABLE public.daily_scripts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can read own scripts" ON public.daily_scripts;
DROP POLICY IF EXISTS "Users can insert own scripts" ON public.daily_scripts;
DROP POLICY IF EXISTS "Users can update own scripts" ON public.daily_scripts;
DROP POLICY IF EXISTS "Users can delete own scripts" ON public.daily_scripts;

CREATE POLICY "Users can read own scripts"
    ON public.daily_scripts
    FOR SELECT
    TO authenticated
    USING (auth.uid() = user_id);

CREATE POLICY "Users can insert own scripts"
    ON public.daily_scripts
    FOR INSERT
    TO authenticated
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update own scripts"
    ON public.daily_scripts
    FOR UPDATE
    TO authenticated
    USING (auth.uid() = user_id)
    WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can delete own scripts"
    ON public.daily_scripts
    FOR DELETE
    TO authenticated
    USING (auth.uid() = user_id);

-- -----------------------------------------------------------------------------
-- 4. OTHER USER-OWNED TABLES: Tighten role from {public} to {authenticated}
-- -----------------------------------------------------------------------------
ALTER TABLE public.user_profiles ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can read own profile" ON public.user_profiles;
DROP POLICY IF EXISTS "Users can insert own profile" ON public.user_profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON public.user_profiles;
DROP POLICY IF EXISTS "Users can delete own profile" ON public.user_profiles;

CREATE POLICY "Users can read own profile"
    ON public.user_profiles FOR SELECT TO authenticated
    USING (auth.uid() = user_id);
CREATE POLICY "Users can insert own profile"
    ON public.user_profiles FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);
CREATE POLICY "Users can update own profile"
    ON public.user_profiles FOR UPDATE TO authenticated
    USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE POLICY "Users can delete own profile"
    ON public.user_profiles FOR DELETE TO authenticated
    USING (auth.uid() = user_id);

ALTER TABLE public.achievements ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can read own achievements" ON public.achievements;
DROP POLICY IF EXISTS "Users can insert own achievements" ON public.achievements;
CREATE POLICY "Users can read own achievements"
    ON public.achievements FOR SELECT TO authenticated
    USING (auth.uid() = user_id);
CREATE POLICY "Users can insert own achievements"
    ON public.achievements FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

ALTER TABLE public.ai_feedback ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can read own feedback" ON public.ai_feedback;
DROP POLICY IF EXISTS "Users can insert own feedback" ON public.ai_feedback;
CREATE POLICY "Users can read own feedback"
    ON public.ai_feedback FOR SELECT TO authenticated
    USING (auth.uid() = user_id);
CREATE POLICY "Users can insert own feedback"
    ON public.ai_feedback FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

ALTER TABLE public.challenge_extensions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can read own extensions" ON public.challenge_extensions;
DROP POLICY IF EXISTS "Users can insert own extensions" ON public.challenge_extensions;
CREATE POLICY "Users can read own extensions"
    ON public.challenge_extensions FOR SELECT TO authenticated
    USING (auth.uid() = user_id);
CREATE POLICY "Users can insert own extensions"
    ON public.challenge_extensions FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);

ALTER TABLE public.notification_settings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can read own notification settings" ON public.notification_settings;
DROP POLICY IF EXISTS "Users can insert own notification settings" ON public.notification_settings;
DROP POLICY IF EXISTS "Users can update own notification settings" ON public.notification_settings;
CREATE POLICY "Users can read own notification settings"
    ON public.notification_settings FOR SELECT TO authenticated
    USING (auth.uid() = user_id);
CREATE POLICY "Users can insert own notification settings"
    ON public.notification_settings FOR INSERT TO authenticated
    WITH CHECK (auth.uid() = user_id);
CREATE POLICY "Users can update own notification settings"
    ON public.notification_settings FOR UPDATE TO authenticated
    USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

ALTER TABLE public.premium_status ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can read own premium status" ON public.premium_status;
CREATE POLICY "Users can read own premium status"
    ON public.premium_status FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

ALTER TABLE public.admin_users ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Admins can read own record" ON public.admin_users;
CREATE POLICY "Admins can read own record"
    ON public.admin_users FOR SELECT TO authenticated
    USING (auth.uid() = user_id);

-- Public read-only catalog tables: explicit anon + authenticated SELECT,
-- and authenticated-only admin write policies.
DROP POLICY IF EXISTS "Anyone can read guides" ON public.guides;
DROP POLICY IF EXISTS "Admins can modify guides" ON public.guides;
CREATE POLICY "Anyone can read guides"
    ON public.guides FOR SELECT TO anon, authenticated
    USING (true);
CREATE POLICY "Admins can modify guides"
    ON public.guides FOR ALL TO authenticated
    USING (EXISTS (SELECT 1 FROM public.admin_users WHERE admin_users.user_id = auth.uid()))
    WITH CHECK (EXISTS (SELECT 1 FROM public.admin_users WHERE admin_users.user_id = auth.uid()));

DROP POLICY IF EXISTS "Anyone can read goal options" ON public.goal_options;
CREATE POLICY "Anyone can read goal options"
    ON public.goal_options FOR SELECT TO anon, authenticated
    USING (true);

DROP POLICY IF EXISTS "Anyone can read language options" ON public.language_options;
CREATE POLICY "Anyone can read language options"
    ON public.language_options FOR SELECT TO anon, authenticated
    USING (true);

DROP POLICY IF EXISTS "Anyone can read onboarding questions" ON public.onboarding_questions;
CREATE POLICY "Anyone can read onboarding questions"
    ON public.onboarding_questions FOR SELECT TO anon, authenticated
    USING (true);

-- -----------------------------------------------------------------------------
-- 5. PUBLIC.AI_RATE_LIMITS: Service-role-only per-user AI generation rate limits
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ai_rate_limits (
    user_id UUID NOT NULL,
    window_type TEXT NOT NULL CHECK (window_type IN ('hourly', 'daily')),
    window_start TIMESTAMPTZ NOT NULL,
    request_count INTEGER NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, window_type, window_start)
);

CREATE INDEX IF NOT EXISTS idx_ai_rate_limits_window_start
    ON public.ai_rate_limits (window_start);

ALTER TABLE public.ai_rate_limits ENABLE ROW LEVEL SECURITY;
-- Intentionally NO policies for anon or authenticated: only service_role may read/write.

CREATE OR REPLACE FUNCTION public.consume_ai_rate_limit(
    p_user_id UUID,
    p_hourly_limit INTEGER DEFAULT 40,
    p_daily_limit INTEGER DEFAULT 150
)
RETURNS TABLE (
    allowed BOOLEAN,
    hourly_count INTEGER,
    daily_count INTEGER,
    retry_after_seconds INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_hour_start TIMESTAMPTZ := date_trunc('hour', v_now);
    v_day_start TIMESTAMPTZ := date_trunc('day', v_now);
    v_hourly INTEGER := 0;
    v_daily INTEGER := 0;
BEGIN
    -- Periodic cleanup of stale buckets (> 48h old) for this user
    DELETE FROM public.ai_rate_limits
    WHERE user_id = p_user_id
      AND window_start < v_now - INTERVAL '48 hours';

    SELECT COALESCE(request_count, 0) INTO v_hourly
    FROM public.ai_rate_limits
    WHERE user_id = p_user_id AND window_type = 'hourly' AND window_start = v_hour_start;
    v_hourly := COALESCE(v_hourly, 0);

    SELECT COALESCE(request_count, 0) INTO v_daily
    FROM public.ai_rate_limits
    WHERE user_id = p_user_id AND window_type = 'daily' AND window_start = v_day_start;
    v_daily := COALESCE(v_daily, 0);

    IF v_hourly >= p_hourly_limit THEN
        RETURN QUERY SELECT
            FALSE,
            v_hourly,
            v_daily,
            GREATEST(1, EXTRACT(EPOCH FROM ((v_hour_start + INTERVAL '1 hour') - v_now))::INTEGER);
        RETURN;
    END IF;

    IF v_daily >= p_daily_limit THEN
        RETURN QUERY SELECT
            FALSE,
            v_hourly,
            v_daily,
            GREATEST(1, EXTRACT(EPOCH FROM ((v_day_start + INTERVAL '1 day') - v_now))::INTEGER);
        RETURN;
    END IF;

    INSERT INTO public.ai_rate_limits (user_id, window_type, window_start, request_count, updated_at)
    VALUES (p_user_id, 'hourly', v_hour_start, 1, v_now)
    ON CONFLICT (user_id, window_type, window_start)
    DO UPDATE SET request_count = public.ai_rate_limits.request_count + 1, updated_at = v_now
    RETURNING request_count INTO v_hourly;

    INSERT INTO public.ai_rate_limits (user_id, window_type, window_start, request_count, updated_at)
    VALUES (p_user_id, 'daily', v_day_start, 1, v_now)
    ON CONFLICT (user_id, window_type, window_start)
    DO UPDATE SET request_count = public.ai_rate_limits.request_count + 1, updated_at = v_now
    RETURNING request_count INTO v_daily;

    RETURN QUERY SELECT TRUE, v_hourly, v_daily, 0;
END;
$$;

REVOKE ALL ON FUNCTION public.consume_ai_rate_limit(UUID, INTEGER, INTEGER) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.consume_ai_rate_limit(UUID, INTEGER, INTEGER) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_ai_rate_limit(UUID, INTEGER, INTEGER) TO service_role;

COMMIT;
