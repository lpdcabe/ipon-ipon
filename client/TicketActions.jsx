import {pending} from './Receipts.jsx'
﻿import React from 'react'
const peso=n=>'₱'+n.toLocaleString('en-US')
export function TicketActions({draw,game}){
  const {state,run,busy,ds}=game
  if(state.rerollsLeft==null||draw.saved||pending(state,state.u.id,draw.week))return null
  const {u,members,swaps,rerollsLeft}=state
  const myLimit=members.find(m=>m.id===u.id).firstFiveLimit
  const {week,amount}=draw
  const offer=swaps.find(s=>s.status==='pending'&&s.week===week)
  const incoming=offer?.recipient===u.id
  const partner=offer&&members.find(m=>m.id===(incoming?offer.sender:offer.recipient))
  const actions=(op,data)=>run(op,{ticket:week,entry:JSON.stringify(data)})
  const choices=members.flatMap(m=>{
    const ticket=m.draws.find(d=>d.week===week&&!d.saved)
    if(m.id===u.id||!ticket||ds.some(d=>d.amount===ticket.amount)||m.draws.some(d=>d.amount===amount))return []
    if(week<=5&&(ticket.amount>myLimit||amount>m.firstFiveLimit))return []
    return [{...m,requested:ticket.amount}]
  })
  return <div className="exchange">
    {offer?<div className="offer">
      <strong>{incoming?partner?.name+' offered a swap':'Waiting for '+partner?.name}</strong>
      <p>Give {peso(amount)} · Receive {peso(incoming?offer.offered:offer.requested)}</p>
      {incoming&&<button disabled={busy} onClick={()=>actions('accept',{id:offer.id})}>Accept swap</button>}
      <button className="plain" disabled={busy} onClick={()=>actions(incoming?'decline':'cancel',{id:offer.id})}>{incoming?'Decline':'Cancel request'}</button>
    </div>:<details>
      <summary>Swap draw</summary>
      {choices.length?choices.map(m=><button key={m.id} disabled={busy} onClick={()=>{
        if(confirm('Offer '+peso(amount)+' for '+m.name+'’s '+peso(m.requested)+'? They must accept.'))
          actions('offer',{uid:m.id,amount,requested:m.requested})
      }}>{m.name} · {peso(m.requested)}</button>):<p>No eligible swap yet. Both members need different pending tickets for this week, with no duplicates in either pool.</p>}
    </details>}
    <button disabled={busy||!rerollsLeft||ds.length===52} onClick={()=>{
      if(confirm('Use 1 of '+rerollsLeft+' rerolls to replace '+peso(amount)+'? The old ticket returns to your pool. Any offer for this ticket will close.'))
        actions('reroll',{amount})
    }}>{ds.length===52?'Pool empty':'Reroll · '+rerollsLeft+' left'}</button>
  </div>
}

export function Changes({state}){
  if(!state.rerolls)return null
  const rows=[...state.rerolls.map(r=>({id:r.id,week:r.week,from:r.before_amount,to:r.after_amount,label:'Reroll'})),
    ...(state.freeDraws||[]).filter(r=>r.member_id===state.u.id).map(r=>({id:'free-'+r.week,week:r.week,from:r.previous,to:r.replacement,label:'Free reroll'})),
    ...state.swaps.filter(s=>s.status==='accepted').map(s=>{
      const sent=s.sender===state.u.id
      const partner=state.members.find(m=>m.id===(sent?s.recipient:s.sender))
      return {id:s.id,week:s.week,from:sent?s.offered:s.requested,to:sent?s.requested:s.offered,label:'Swap with '+partner?.name}
    })]
  if(!rows.length)return null
  return <details><summary>Draw changes ({rows.length})</summary>
    {rows.sort((a,b)=>b.week-a.week).map(r=><p key={r.id}>Week {r.week} · {r.label} · {peso(r.from)} → {peso(r.to)}</p>)}
  </details>
}
