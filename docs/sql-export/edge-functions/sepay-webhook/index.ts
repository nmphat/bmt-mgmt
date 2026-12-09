import 'jsr:@supabase/functions-js/edge-runtime.d.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { processTransfer, type SepayTx } from './logic.ts'

console.info('SePay Webhook Server Started')

Deno.serve(async (req: Request) => {
  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')!
    const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    const sepayApiToken = Deno.env.get('SEPAY_API_TOKEN')

    // Fail closed: without a configured token anyone could POST a fake "money in" and mark debts paid.
    if (!sepayApiToken) {
      return new Response(JSON.stringify({ error: 'SEPAY_API_TOKEN is not configured' }), {
        status: 500,
      })
    }
    if (req.headers.get('Authorization') !== `Apikey ${sepayApiToken}`) {
      return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401 })
    }

    const body = await req.json()
    const transactions: SepayTx[] = Array.isArray(body) ? body : [body]
    const supabase = createClient(supabaseUrl, supabaseServiceKey)

    const logs: string[] = []
    for (const tx of transactions) logs.push(await processTransfer(supabase, tx))

    return new Response(JSON.stringify({ success: true, logs }), {
      headers: { 'Content-Type': 'application/json' },
    })
  } catch (err) {
    console.error(err)
    // 5xx so SePay retries; processTransfer is idempotent (transaction_id is unique).
    return new Response(JSON.stringify({ error: (err as Error).message }), { status: 500 })
  }
})
