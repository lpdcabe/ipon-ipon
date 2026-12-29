import test from 'node:test'
import assert from 'node:assert/strict'
import {schedule} from './client/calendar.js'

test('Manila Sunday boundaries and streaks',()=>{
  const draws=[
    {week:1,saved:'2099-01-10T15:59:59Z'},
    {week:2,saved:'2099-01-10T16:00:00Z'},
    {week:3,saved:'2099-01-24T16:00:00Z'}
  ]
  const active=schedule('2099-01-04',draws.slice(0,2),3)
  assert.equal(active.weeks.length,52)
  assert.equal(active.current,2)
  assert.equal(active.weeks[2].status,'Ready')
  const late=schedule('2099-01-04',draws,4)
  assert.equal(late.weeks[2].status,'Late')
  assert.equal(late.current,0)
  assert.equal(late.best,2)
})
