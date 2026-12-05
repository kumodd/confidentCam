// Supabase Edge Function: save-script (live slug: qr-sync-user)
// Authenticated script save handler — derives user_id exclusively from verified JWT.

import { serve } from "https://deno.land/std@0.177.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2"

const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

interface ScriptData {
    title: string
    part1?: string
    part2?: string
    part3?: string
    prompt_template?: string
    questionnaire?: object
}

serve(async (req) => {
    if (req.method === 'OPTIONS') {
        return new Response(null, { headers: corsHeaders })
    }

    if (req.method !== 'POST') {
        return new Response(
            JSON.stringify({ error: 'Method not allowed' }),
            { status: 405, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
    }

    try {
        const authHeader = req.headers.get('Authorization')
        if (!authHeader || !authHeader.startsWith('Bearer ')) {
            return new Response(
                JSON.stringify({ error: 'Unauthorized: valid user session required.' }),
                { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
            )
        }

        const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
        const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
        if (!supabaseUrl || !supabaseServiceKey) {
            return new Response(
                JSON.stringify({ error: 'Server configuration error' }),
                { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
            )
        }

        const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
            auth: { autoRefreshToken: false, persistSession: false },
        })

        const token = authHeader.slice('Bearer '.length).trim()
        const { data: { user }, error: authError } = await supabaseAdmin.auth.getUser(token)
        if (authError || !user) {
            return new Response(
                JSON.stringify({ error: 'Unauthorized: invalid or expired session.' }),
                { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
            )
        }

        const scriptData: ScriptData = await req.json()

        if (!scriptData.title || typeof scriptData.title !== 'string' || !scriptData.title.trim()) {
            return new Response(
                JSON.stringify({ error: 'title is required' }),
                { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
            )
        }

        // Always enforce server-derived user.id (never trust client-supplied user_id)
        const { data, error } = await supabaseAdmin
            .from('content_scripts')
            .insert({
                user_id: user.id,
                title: scriptData.title.trim(),
                part1: scriptData.part1 || '',
                part2: scriptData.part2 || '',
                part3: scriptData.part3 || '',
                prompt_template: scriptData.prompt_template || null,
                questionnaire: scriptData.questionnaire || null,
                is_recorded: false,
                created_at: new Date().toISOString(),
                updated_at: new Date().toISOString()
            })
            .select()
            .single()

        if (error) {
            console.error('Database error:', error.message)
            return new Response(
                JSON.stringify({ error: 'Failed to save script' }),
                { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
            )
        }

        return new Response(
            JSON.stringify({ success: true, script: data }),
            { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )

    } catch (error) {
        console.error('Edge function error:', error instanceof Error ? error.message : 'Unknown error')
        return new Response(
            JSON.stringify({ error: 'Internal server error' }),
            { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        )
    }
})
