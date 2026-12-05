// Supabase Edge Function: create_user_record
// This creates the user record in public.users table using service role
// Deploy: supabase functions deploy create_user_record

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

serve(async (req) => {
    // Handle CORS preflight
    if (req.method === 'OPTIONS') {
        return new Response('ok', { headers: corsHeaders })
    }

    try {
        // Get auth token from request
        const authHeader = req.headers.get('Authorization')
        if (!authHeader || !authHeader.startsWith('Bearer ')) {
            return new Response(
                JSON.stringify({ error: 'Unauthorized: missing Authorization header' }),
                {
                    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                    status: 401,
                }
            )
        }

        // Parse optional request body (phone fallback only; never trust body email over verified JWT)
        let phone: string | null = null
        try {
            const parsed = await req.json()
            if (typeof parsed?.phone === 'string' && parsed.phone.trim()) {
                phone = parsed.phone.trim()
            }
        } catch {
            // Empty body is fine
        }

        // Create Supabase client with service role (admin privileges)
        const supabaseAdmin = createClient(
            Deno.env.get('SUPABASE_URL') ?? '',
            Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
            {
                auth: {
                    autoRefreshToken: false,
                    persistSession: false,
                },
            }
        )

        // Get user from JWT
        const token = authHeader.slice('Bearer '.length).trim()
        const { data: { user }, error: userError } = await supabaseAdmin.auth.getUser(token)

        if (userError || !user) {
            return new Response(
                JSON.stringify({ error: 'Unauthorized: invalid or expired token' }),
                {
                    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                    status: 401,
                }
            )
        }

        console.log(`Ensuring user record for: ${user.id}`)

        // Check if user already exists
        const { data: existingUser } = await supabaseAdmin
            .from('users')
            .select('id')
            .eq('id', user.id)
            .maybeSingle()

        if (existingUser) {
            console.log('User already exists, returning existing data')
            const { data: userData } = await supabaseAdmin
                .from('users')
                .select('*')
                .eq('id', user.id)
                .single()

            return new Response(
                JSON.stringify({ success: true, user: userData, isNew: false }),
                {
                    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                    status: 200,
                }
            )
        }

        // Insert new user record using verified identity fields from Supabase Auth
        const { data: newUser, error: insertError } = await supabaseAdmin
            .from('users')
            .insert({
                id: user.id,
                email: user.email || null,
                phone: user.phone || phone || null,
                created_at: new Date().toISOString(),
                updated_at: new Date().toISOString(),
            })
            .select()
            .single()

        if (insertError) {
            console.error('Error inserting user:', insertError)
            throw new Error(`Failed to create user record: ${insertError.message}`)
        }

        console.log('User record created:', newUser.id)

        // Create user_progress record
        const { error: progressError } = await supabaseAdmin
            .from('user_progress')
            .insert({
                user_id: user.id,
                current_day: 0,
                total_days_completed: 0,
                streak_count: 0,
                warmup_0_done: false,
                warmup_1_done: false,
                warmup_2_done: false,
                created_at: new Date().toISOString(),
                updated_at: new Date().toISOString(),
            })

        if (progressError) {
            console.error('Error creating progress:', progressError)
            // Don't fail, user was created
        } else {
            console.log('User progress created')
        }

        return new Response(
            JSON.stringify({ success: true, user: newUser, isNew: true }),
            {
                headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                status: 200,
            }
        )
    } catch (error) {
        console.error('Error in create_user_record function:', error)
        return new Response(
            JSON.stringify({ error: error.message }),
            {
                headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                status: 400,
            }
        )
    }
})
