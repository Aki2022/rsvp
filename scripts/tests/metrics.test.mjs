import test from 'node:test'
import assert from 'node:assert/strict'
import { Trial } from '../metrics-trial.mjs'

const day = Date.UTC(2026, 11, 31) / 86400000
const row = { day, readings: 1, spoken: 1, correct: 3, questions: 4 }
function sample() {
  const trial = new Trial()
  trial.ticket = trial.register('a', day)
  return trial
}

test('accept only exact fields, registered ID and previous UTC day', () => {
  for (const bad of [{text:'x'}, {day:day-1}, {day:day+1}, {spoken:2}, {readings:1001},
    {correct:5}, {questions:1001}, {correct:-1}, {spoken:0.5}, {correct:NaN},
    {spoken:0, readings:0, correct:0, questions:0}]) {
    assert.equal(sample().receive('a', {...row,...bad}, day+1), 'invalid')
  }
  assert.equal(sample().receive('b',row,day+1),'invalid')
  assert.equal(sample().receive('a',{...row,day:day-1},day),'invalid')
})

test('identical retry is harmless, conflict disables participation', () => {
  const t = sample()
  assert.equal(t.receive('a',row,day+1),'accepted')
  assert.equal(t.receive('a',{...row},day+1),'duplicate')
  assert.equal(t.receive('a',{...row,spoken:0},day+1),'conflict')
  assert.equal(t.receive('a',row,day+1),'invalid')
})

test('stop intake on unknown usage or exhausted budget but allow removal', () => {
  for (const usage of [null, {}, {requests:50000,reads:0,writes:0,bytes:0},
    {requests:0,reads:0,writes:49995,bytes:0}]) {
    const t = sample()
    t.usage = usage
    assert.equal(t.receive('a',row,day+1),'stopped')
    assert.equal(t.register('b',day+1),false)
    assert.equal(t.remove('a', t.ticket, day+1),true)
  }
})

test('expire and restart without restoring old registrations', () => {
  const t = sample()
  t.receive('a',row,day+1)
  t.expire(day+80)
  assert.equal(t.receive('a',{...row,day:day+79},day+80),'invalid')
  assert.equal(new Trial().receive('a',row,day+1),'invalid')
})

test('monthly D7 excludes quiz-only activity and suppresses small groups', () => {
  for (const size of [19,20]) {
    const t = new Trial()
    const ids = Array.from({length:size}, (_,i) => String(i))
    for (const id of ids) assert.ok(t.register(id,day))
    for (const id of ids) assert.equal(t.receive(id,row,day+1),'accepted')
    for (const id of ids) {
      const followUp = {...row,day:day+7,readings:Number(id)<10?1:0,spoken:0}
      assert.equal(t.receive(id,followUp,day+8),'accepted')
    }
    assert.equal(t.month(day, day+8), null)
    assert.deepEqual(t.month(day, day+9), size === 20 ? {cohort:20,returning:10} : null)
    assert.equal(t.month(day, day+9), null)
  }
})

test('daily registration cap, manual stop and revocation', () => {
  const t = new Trial()
  const ticket = t.register('0',day)
  for (let i=1;i<100;i++) assert.ok(t.register(String(i), day))
  assert.equal(t.register('extra', day), false)
  t.stopped = true
  assert.equal(t.receive('0',row,day+1),'stopped')
  assert.ok(t.remove('0',ticket,day+1))
  t.stopped = false
  assert.equal(t.receive('0',row,day+1),'invalid')
})

test('old or forged deletion capability cannot remove a new registration', () => {
  const t = sample()
  assert.equal(t.remove('a',Symbol(),day),false)
  assert.ok(t.remove('a',t.ticket,day))
  const next = t.register('a',day)
  assert.equal(t.remove('a',t.ticket,day),false)
  assert.ok(t.remove('a',next,day))
  assert.ok(t.deletionUsage.writes > 0)
})

test('bad IDs do not exhaust valid intake and deletion has independent stops', () => {
  const t = sample()
  for(let i=0;i<1100;i++) t.receive('unknown',row,day+1)
  assert.equal(t.receive('a',row,day+1),'accepted')
  t.deletionUsage.writes = 40000
  assert.equal(t.remove('a',t.ticket,day+1),false)
  assert.ok(t.remove('a',t.ticket,day+2))
})

test('a recovery snapshot is quarantined until expiry and cannot seed a restart', () => {
  const t = sample()
  t.receive('a',row,day+1)
  t.remove('a',t.ticket,day+1)
  assert.equal(t.recoveryCount(day+7),1)
  const active = t.register('b',day+1)
  assert.ok(active)
  const fresh = t.restartEmpty()
  assert.equal(fresh.recoveryCount(day+7),2)
  assert.equal(fresh.remove('b',active,day+7),false)
  assert.equal(fresh.receive('a',{...row,day:day+6},day+7),'invalid')
  const newTicket = fresh.register('a',day+7)
  assert.equal(fresh.remove('a',t.ticket,day+7),false)
  assert.equal(fresh.recoveryCount(day+8),0)
  assert.equal(fresh.remove('a',newTicket,day+8),true)
  assert.equal(fresh.recoveryCount(day+8),1)
})
