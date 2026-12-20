// No public entry point. Only test-worker.mjs can currently supply the local gates.
const fields = ['day','readings','spoken','correct','questions']
const dayMs = 86400000
const randomKey = () => crypto.randomUUID().replaceAll('-', '') + crypto.randomUUID().replaceAll('-', '')
async function digest(secret) {
  const hash = await crypto.subtle.digest('SHA-256',new TextEncoder().encode(secret))
  return Array.from(new Uint8Array(hash), n=>n.toString(16).padStart(2,'0')).join('')
}
function response(status, data) {
  return new Response(data ? JSON.stringify(data) : null, {
    status, headers:{'Cache-Control':'no-store','Content-Type':'application/json'}
  })
}

function valid(row, today) {
  return Object.keys(row).length===fields.length &&
    fields.every(k=>Object.hasOwn(row,k) && Number.isSafeInteger(row[k]) && row[k]>=0) &&
    row.day===today-1 && row.readings<=1000 && row.questions<=1000 &&
    row.correct<=row.questions && row.spoken<=row.readings && row.readings+row.questions>0
}

// Reserve before mutation. A failed operation consumes its slot, never a second bucket.
async function reserve(db, day, kind, limit) {
  const result = await db.prepare(`INSERT INTO quota VALUES(?,?,1)
    ON CONFLICT(day,kind) DO UPDATE SET used=used+1 WHERE used<? RETURNING used`)
    .bind(day,kind,limit).first()
  return result !== null
}

export async function handle(req, env, today = Math.floor(Date.now()/dayMs)) {
  const url = new URL(req.url)
  const path = url.pathname
  if (url.protocol!=='https:' || url.search || req.method!=='POST' ||
      !['/register','/daily','/remove'].includes(path)) return response(400)
  if ((path==='/remove' ? env.DELETE : env.INTAKE)!=='local') return response(503)
  const token = /^Bearer ([a-f0-9]{64})$/.exec(req.headers.get('Authorization') ?? '')
  if (!token) return response(403)
  if (req.headers.get('Content-Type')!=='application/json' ||
      !req.body || Number(req.headers.get('Content-Length'))>512) return response(400)
  let data
  try {
    const reader = req.body.getReader()
    const bytes = new Uint8Array(512)
    let size = 0
    while (true) {
      const {value,done} = await reader.read()
      if (done) break
      if (size+value.length>512) { await reader.cancel(); return response(413) }
      bytes.set(value,size)
      size += value.length
    }
    data = JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes.subarray(0,size)))
    if (!data || typeof data!=='object' || Array.isArray(data) ||
        (path==='/daily' ? !valid(data,today) : Object.keys(data).length!==0)) return response(400)
  } catch { return response(400) }

  const db = env.DB
  const query = (sql,...args) => db.prepare(sql).bind(...args)
  try {
    const hash = await digest(token[1])
    if (path==='/register') {
      if (!await query('SELECT 1 FROM tickets WHERE hash=? AND expires>?',hash,today).first()) return response(403)
      if (!await reserve(db,today,'register',100)) return response(429)
      const upload = randomKey(), removal = randomKey()
      const [insert] = await db.batch([
        query('INSERT INTO accounts(upload,removal,start) SELECT ?,?,? FROM tickets WHERE hash=? AND expires>?',
              await digest(upload),await digest(removal),today,hash,today),
        query('DELETE FROM tickets WHERE hash=?',hash)
      ])
      return insert.meta.changes===1 ? response(201,{upload,removal}) : response(403)
    }
    if (path==='/remove') {
      const receipt = await digest('receipt:'+token[1])
      if (!await query('SELECT 1 FROM accounts WHERE removal=?',hash).first()) {
        const acknowledged = await query('SELECT 1 FROM receipts WHERE key=? AND expires>?',receipt,today).first()
        if (!acknowledged) return response(403)
      }
      if (!await reserve(db,today,'remove',200)) return response(429)
      // Concurrent requests share the same receipt, including the first deletion.
      const [,attempt] = await db.batch([
        query('INSERT OR IGNORE INTO receipts SELECT ?,?,?,0 FROM accounts WHERE removal=?',
              receipt,today+7,today,hash),
        query(`UPDATE receipts SET day=?, used=CASE WHEN day=? THEN used+1 ELSE 1 END
          WHERE key=? AND expires>? AND (day<? OR (day=? AND used<3))`,
          today,today,receipt,today,today,today),
        query('DELETE FROM accounts WHERE removal=?',hash)
      ])
      return response(attempt.meta.changes===1 ? 204 : 429)
    }
    const user = await query('SELECT start FROM accounts WHERE upload=? AND disabled=0',hash).first()
    if (!user || data.day<user.start || today>=user.start+80) return response(403)
    if (!await reserve(db,today,'send',1000)) return response(429)
    const values = fields.map(k=>data[k])
    // Recheck authorization inside the transaction so a racing deletion wins.
    const [,disable,active] = await db.batch([
      query(`INSERT OR IGNORE INTO daily SELECT upload,?,?,?,?,? FROM accounts
        WHERE upload=? AND disabled=0`,...values,hash),
      query(`UPDATE accounts SET disabled=1 WHERE upload=? AND disabled=0 AND EXISTS
        (SELECT 1 FROM daily WHERE upload=? AND day=? AND
        (readings<>? OR spoken<>? OR correct<>? OR questions<>?))`,hash,hash,...values),
      query('SELECT 1 FROM daily JOIN accounts USING(upload) WHERE upload=? AND day=? AND disabled=0',hash,data.day)
    ])
    if (disable.meta.changes) return response(409)
    return response(active.results.length ? 204 : 403)
  } catch { return response(503) }
}

export async function maintain(env, today = Math.floor(Date.now()/dayMs)) {
  if (env.DELETE!=='local') throw new Error('maintenance disabled')
  const db = env.DB
  const date = new Date(today*dayMs)
  if (date.getUTCDate()===9) {
    const y = date.getUTCFullYear(), m = date.getUTCMonth()
    const first = Date.UTC(y,m-1,1)/dayMs, next = Date.UTC(y,m,1)/dayMs
    // A null row seals suppressed months without retaining small cell counts.
    await db.prepare(`INSERT OR IGNORE INTO monthly
      WITH initial AS (
        SELECT a.upload, (SELECT min(day) FROM daily d WHERE d.upload=a.upload
          AND d.day<a.start+30 AND d.readings>0) AS first_day
        FROM accounts a WHERE a.start>=? AND a.start<? AND a.disabled=0
      ), totals AS (
        SELECT count(*) AS n, count(d.upload) AS r FROM initial i
        LEFT JOIN daily d ON d.upload=i.upload AND d.day=i.first_day+7 AND d.readings>0
        WHERE i.first_day>=? AND i.first_day<?
      )
      SELECT ?, CASE WHEN min(r,n-r)>=10 THEN n END,
                CASE WHEN min(r,n-r)>=10 THEN r END FROM totals`)
      .bind(first-29,next,first,next,first).run()
  }
  await db.batch([
    db.prepare('DELETE FROM accounts WHERE start<=?').bind(today-80),
    db.prepare('DELETE FROM receipts WHERE expires<=?').bind(today),
    db.prepare('DELETE FROM tickets WHERE expires<=?').bind(today),
    db.prepare('DELETE FROM quota WHERE day<?').bind(today)
  ])
}
