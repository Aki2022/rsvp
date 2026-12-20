import { handle, maintain } from './worker.mjs'

const key = () => crypto.randomUUID().replaceAll('-', '') + crypto.randomUUID().replaceAll('-', '')
const day = Date.UTC(2026, 11, 31) / 86400000

async function verify(DB) {
  const env = { DB, INTAKE: 'local', DELETE: 'local' }
  const sql = (q, ...args) => DB.prepare(q).bind(...args)
  const count = async table => (await DB.prepare('SELECT count(*) AS n FROM '+table).first()).n
  function check(condition, label) { if (!condition) throw new Error(label) }
  const request = (path, secret, body, today = day+1, config = env) =>
    handle(new Request('https://example.invalid/'+path, {
      method:'POST', headers:{Authorization:'Bearer '+secret,'Content-Type':'application/json'},
      body:JSON.stringify(body)
    }),config,today)
  const ticket = key()
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(ticket))
  const digest = Array.from(new Uint8Array(bytes), n=>n.toString(16).padStart(2,'0')).join('')
  await sql('INSERT INTO tickets(hash,expires) VALUES (?,?)',digest,day+1).run()
  check((await request('register',ticket,{},day,{ DB })).status===503,'fail closed')
  const registrations = await Promise.all([request('register',ticket,{},day),request('register',ticket,{},day)])
  check(registrations.map(r=>r.status).sort().join(',')==='201,403','concurrent ticket redemption')
  const registration = registrations.find(r=>r.status===201)
  check(registration.status===201,'register')
  const { upload, removal } = await registration.json()
  check(upload && removal && upload!==removal,'independent keys')
  check((await request('register',ticket,{},day)).status===403,'ticket replay')
  const row = { day, readings:1, spoken:1, correct:2, questions:3 }
  for (const bad of [{text:'x'},{day:day-1},{correct:4},{readings:1001},{spoken:-1},{readings:1.1}])
    check((await request('daily',upload,{...row,...bad})).status===400,'strict data')
  check((await request('daily',removal,row)).status===403,'wrong key')
  const replies = await Promise.all([request('daily',upload,row),request('daily',upload,row)])
  check(replies.every(r=>r.status===204) && await count('daily')===1,'idempotent')
  check((await request('daily',upload,{...row,correct:1})).status===409,'conflict')
  check((await request('daily',upload,row)).status===403,'suspended')
  check((await request('remove',upload,{})).status===403,'not deletion key')
  const paused = {...env,INTAKE:'off'}
  check((await request('remove',removal,{},day+1,paused)).status===204,'withdraw')
  check((await request('remove',removal,{},day+1,paused)).status===204,'deletion retry')
  const retries = await Promise.all([request('remove',removal,{}),request('remove',removal,{})])
  check(retries.map(r=>r.status).sort().join(',')==='204,429','three deletion requests per day')
  check((await request('remove',removal,{},day+2)).status===204,'next UTC day')
  await sql("INSERT INTO quota VALUES(?, 'remove', 200)",day+3).run()
  check((await request('remove',removal,{},day+3)).status===429,'retry uses global quota')
  check((await request('remove',removal,{},day+8)).status===403,'receipt expiry before cleanup')
  check((await count('accounts'))===0 && (await count('daily'))===0,'cascade')
  check((await request('daily',upload,row)).status===403,'late arrival')
  for(let i=0;i<20;i++) {
    await sql('INSERT INTO accounts(upload,removal,start) VALUES(?,?,?)','u'+i,'r'+i,day).run()
    await sql('INSERT INTO daily VALUES(?,?,?,?,?,?)','u'+i,day,1,0,0,0).run()
    if(i<10) await sql('INSERT INTO daily VALUES(?,?,?,?,?,?)','u'+i,day+7,1,0,0,0).run()
  }
  await maintain(env,day+8)
  check(await count('monthly')===0,'not mature')
  await maintain(env,day+9)
  const summary = await DB.prepare('SELECT * FROM monthly').first()
  check(summary?.cohort===20 && summary.returning_count===10,'retention')
  await sql('DELETE FROM accounts WHERE upload=?','u0').run()
  await maintain(env,day+9)
  check((await DB.prepare('SELECT cohort FROM monthly').first()).cohort===20,'sealed month')
  await maintain(env,day+80)
  check(await count('receipts')===0,'expired deletion receipt')
  check(await count('accounts')===0 && await count('daily')===0,'expiry')
}
export default {
  async fetch(req,env) {
    if(new URL(req.url).pathname==='/ready') return new Response('rsvp-local-check')
    if(req.method!=='POST') return new Response(null,{status:405})
    try { await verify(env.DB); return new Response('PASS') }
    catch(e) { return new Response('FAIL '+e.message.slice(0,180),{status:500}) }
  }
}
