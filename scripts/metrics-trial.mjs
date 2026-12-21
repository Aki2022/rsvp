// Synthetic data only. This process has no network, credentials or persistence.
// IDs stand for already authenticated principals. Day numbers are UTC epoch days.
const DAY = 86400000
const fields = ['day', 'readings', 'spoken', 'correct', 'questions']
const limits = { requests: 50000, reads: 2500000, writes: 50000, bytes: 250000000 }
const emptyUsage = () => ({ requests: 0, reads: 0, writes: 0, bytes: 0 })

export class Trial {
  #accounts = new Map()
  #sealed = new Set()
  #quarantine = []

  // Model inaccessible service backups. No restoration or row access API.
  #discard(id, day) {
    this.#quarantine.push({ until: day + 7, snapshot: this.#accounts.get(id) })
    this.#accounts.delete(id)
  }

  recoveryCount(today) {
    this.#quarantine = this.#quarantine.filter(entry => entry.until > today)
    return this.#quarantine.length
  }

  restartEmpty() {
    for (const id of this.#accounts.keys()) this.#discard(id, this.#today)
    // Preserve quota and publication guards independently of the empty data store.
    return this
  }
  #today = -1
  #counts = {}
  usage = emptyUsage()
  deletionUsage = emptyUsage()
  rejectedUsage = emptyUsage()
  stopped = false

  // Simulated service-wide usage includes the pending operation's storage estimate.
  #reserve(kind, today, cap) {
    if (!Number.isSafeInteger(today) || today < this.#today) return false
    if (today !== this.#today) {
      this.#today = today
      this.#counts = { register: 0, send: 0, remove: 0, rejected: 0 }
      this.deletionUsage = emptyUsage()
      this.rejectedUsage = emptyUsage()
    }
    if (this.#counts[kind] >= cap) return false
    if (kind === 'remove') {
      // Separate reserve, including up to 80 daily rows plus account and index work.
      const used = this.deletionUsage
      if (!used || ![used.requests,used.reads,used.writes].every(n => Number.isSafeInteger(n) && n >= 0)
          || used.requests >= 1000 || used.reads + 200 > 200000 || used.writes + 200 > 40000) return false
      used.requests++
      used.reads += 200
      used.writes += 200
    } else if (kind === 'rejected') {
      this.rejectedUsage.requests++
      this.rejectedUsage.reads++
    } else {
      if (this.stopped || !this.usage) return false
      const cost = { requests: 1, reads: 20, writes: 10, bytes: 0 }
      for (const [key, max] of Object.entries(limits)) {
        const used = this.usage[key]
        if (!Number.isSafeInteger(used) || used < 0 || used + cost[key] >= max) return false
      }
      for (const key of Object.keys(cost)) this.usage[key] += cost[key]
    }
    this.#counts[kind]++
    return true
  }

  register(id, today) {
    if (!id || this.#accounts.has(id) || !this.#reserve('register', today, 100)) return false
    // Non-serializable capability for synthetic tests only, not a wire credential.
    const ticket = Symbol()
    this.#accounts.set(id, { start: today, rows: new Map(), ticket })
    return ticket
  }

  receive(id, row, today) {
    const account = this.#accounts.get(id)
    if (!account || account.disabled || today >= account.start + 80) {
      return this.#reserve('rejected',today,500) ? 'invalid' : 'stopped'
    }
    if (!this.#reserve('send', today, 1000)) return 'stopped'
    if (!row || Object.keys(row).length !== fields.length ||
        !fields.every(k => Object.hasOwn(row,k) && Number.isSafeInteger(row[k]) && row[k] >= 0) ||
        row.day !== today-1 || row.day < account.start || row.day >= account.start+80 ||
        row.readings > 1000 || row.questions > 1000 || row.spoken > row.readings ||
        row.correct > row.questions || row.readings + row.questions === 0) return 'invalid'
    const old = account.rows.get(row.day)
    if (old) {
      if (fields.every(k => old[k] === row[k])) return 'duplicate'
      account.disabled = true
      return 'conflict'
    }
    account.rows.set(row.day, {...row})
    return 'accepted'
  }

  remove(id, ticket, today) {
    if (!ticket || this.#accounts.get(id)?.ticket !== ticket) {
      this.#reserve('rejected',today,500)
      return false
    }
    if (!this.#reserve('remove', today, 1000)) return false
    this.#discard(id, today)
    return true
  }

  expire(today) {
    this.recoveryCount(today)
    for (const [id, account] of this.#accounts) {
      if (today >= account.start + 80) this.#discard(id, today)
    }
  }

  // One pass over a synthetic fixture, not a database query or production quota meter.
  month(memberDay, today) {
    const date = new Date(memberDay * DAY)
    const y = date.getUTCFullYear(), m = date.getUTCMonth()
    const first = Date.UTC(y,m,1)/DAY, next = Date.UTC(y,m+1,1)/DAY
    if (today !== next+8 || this.#sealed.has(first)) return null
    this.#sealed.add(first)
    let cohort = 0, returning = 0
    for (const account of this.#accounts.values()) {
      if (account.disabled) continue
      const initial = [...account.rows.values()].find(r => r.readings && r.day < account.start+30)
      if (!initial || initial.day < first || initial.day >= next) continue
      cohort++
      if (account.rows.get(initial.day+7)?.readings) returning++
    }
    return Math.min(returning, cohort-returning) < 10 ? null : {cohort, returning}
  }
}
