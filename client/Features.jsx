import React,{useState} from 'react'

const money=n=>'₱'+n.toLocaleString('en-US',{maximumFractionDigits:2})
const manila=t=>new Date(new Date(t).getTime()+28800000).toISOString().slice(0,10)
export const total=entries=>entries.reduce((sum,d)=>sum+Math.round(d.amount*100),0)/100
const post=(run,op,data,ticket)=>run(op,{entry:JSON.stringify(data),ticket})

export function Countdown({g}){
  if(!g.departure)return null
  const days=(Date.parse(g.departure)-Date.parse(manila(Date.now())))/86400000
  return <aside className="trip"><strong>✈ Vietnam · {days>0?days+' day'+(days===1?'':'s')+' to go':days===0?'Departure today!':'Trip started'}</strong>
  <span>{new Date(g.departure+'T00:00:00Z').toLocaleDateString('en-PH',{dateStyle:'long',timeZone:'UTC'})}</span></aside>
}

export function Extra({run,busy}){
  const [id,set]=useState(()=>crypto.randomUUID())
  const [notice,message]=useState('')
  return <details className="extra"><summary>＋ Record extra deposit</summary>
    <form onSubmit={async e=>{
      e.preventDefault()
      const form=e.currentTarget,amount=form.elements.amount.value
      if(await post(run,'extra',{amount,id})){
        message(money(Number(amount))+' recorded.');form.reset();set(crypto.randomUUID())
      }
    }}>
      <label>Extra savings (₱)<input disabled={!!busy} name="amount" type="number" inputMode="decimal" required min=".01" max="1000000" step=".01" onChange={()=>{set(crypto.randomUUID());message('')}}/></label>
      <p>Record money already set aside. This adds to your trip balance without completing a ticket.</p>
      <button disabled={!!busy}>Record deposit</button><p role="status">{notice}</p>
    </form></details>
}

export function ExtrasList({items}){
  if(!items.length)return null
  return <><h3>Extra deposits · {money(total(items))}</h3>
    {items.map(d=><p key={d.id}>{manila(d.saved)} · {money(d.amount)}</p>)}</>
}

export function Insights({draws,extras,best}){
  const deposits=draws.filter(d=>d.saved)
  const months=new Map()
  for(const d of [...deposits,...extras]){
    const key=manila(d.saved).slice(0,7)
    if(!months.has(key))months.set(key,[])
    months.get(key).push(d)
  }
  const rows=[...months].sort(([a],[b])=>b.localeCompare(a)).map(([k,v])=>[k,total(v)])
  const peak=Math.max(1,...rows.map(r=>r[1]))
  const badges=[['★ First save',deposits.length>0],['✦ Extra effort',extras.length>0],['🔥 Four-week streak',best>=4],['◆ Halfway',deposits.length>=26],['🏆 All 52',deposits.length===52]]
  return <section className="insights"><article><h3>Monthly savings</h3>
    <p>Confirmed tickets and extra deposits by month in Manila.</p>
    {rows.length?rows.map(([key,value])=><div className="bar" key={key}>
      <span>{key}</span><progress value={value} max={peak}/><strong>{money(value)}</strong>
    </div>):<p>Your first deposit will start the chart.</p>}</article>
    <article><h3>Achievements · {badges.filter(b=>b[1]).length}/{badges.length}</h3>
    <div className="badges">{badges.map(([label,won])=><span key={label} className={won?'won':''}>{label} · {won?'Earned':'Locked'}</span>)}</div>
    </article></section>
}

function Correction({member,items,run,busy}){
  const [key,choose]=useState('')
  const pending=items.find(d=>(d.id||String(d.week))===key)
  if(!items.length)return <p>No deposits to correct.</p>
  return <details><summary>Correct a deposit</summary>
    <form onSubmit={async e=>{
      e.preventDefault()
      const reason=e.currentTarget.elements.reason.value
      if(!pending||!confirm('Confirm correction for '+member.name+' · '+money(pending.amount)+'?'))return
      if(await post(run,'correct',{uid:member.id,extra:pending.id,saved:pending.saved,reason},pending.week))choose('')
    }}>
      <label>Deposit<select required value={key} onChange={e=>choose(e.target.value)}>
        <option value="">Choose deposit</option>
        {items.map(d=><option key={d.id||d.week} value={d.id||d.week}>{d.week?'Week '+d.week:'Extra'} · {money(d.amount)} · {new Date(d.saved).toLocaleString('en-PH',{timeZone:'Asia/Manila'})}</option>)}
      </select></label>
      {pending&&<><label>Reason<input name="reason" required maxLength={200}/></label>
      <button disabled={!!busy}>{pending.week?'Return ticket to pending':'Void extra deposit'}</button></>}
    </form></details>
}

export function Management({state,run,busy}){
  const {members,directory,g,u,corrections,extras}=state
  if(!directory)return null
  return <article className="manage"><details>
    <summary>Admin · Trip &amp; members</summary>
    <form onSubmit={e=>{e.preventDefault();post(run,'departure',{date:e.currentTarget.elements.departure.value})}}>
      <label>Vietnam departure · Manila date<input key={g.departure} type="date" name="departure" defaultValue={g.departure||''}/></label>
      <button disabled={!!busy}>Save departure date</button>
    </form>
    <p>Pausing blocks IPON access. The member stays in the challenge and their savings and goal remain included.</p>
    {members.map(m=>{
      const info=directory[m.id]
      return <details key={m.id}><summary>{m.name} · {info.active?'Active':'Paused'}</summary>
        <p>{info.email}</p>
        {m.id!==u.id&&<button disabled={!!busy} onClick={()=>{
          if(confirm((info.active?'Pause':'Restore')+' IPON access for '+m.name+'?'))post(run,info.active?'pause':'restore',{uid:m.id})
        }}>{info.active?'Pause access':'Restore access'}</button>}
        <form onSubmit={e=>{e.preventDefault();post(run,'discord',{uid:m.id,discord:e.currentTarget.elements.discord.value.trim()})}}>
          <label>Discord user ID · Friday pending mentions<input key={info.discord} name="discord" inputMode="numeric" pattern="[0-9]{17,20}" placeholder="Blank disables mentions" defaultValue={info.discord||''}/></label>
          <button disabled={!!busy}>Save Discord setting</button>
        </form>
        <Correction member={m} items={[...m.draws.filter(d=>d.saved),...extras.filter(d=>d.uid===m.id)]} run={run} busy={busy}/>
      </details>
    })}
    <details><summary>Correction log ({corrections.length})</summary>
      {corrections.map(c=><p key={c.id}>{manila(c.corrected)} · {members.find(m=>m.id===c.member_id)?.name} · {c.original.week?'Reopened week '+c.original.week:'Voided extra'} · {money(c.original.amount)} · {c.reason}</p>)}
    </details>
  </details></article>
}

export function Theme(){
  const [dark,set]=useState(document.documentElement.dataset.theme==='dark')
  return <button className="copy plain theme" aria-label="Dark mode" aria-pressed={dark} onClick={()=>{
    const mode=dark?'light':'dark'
    document.documentElement.dataset.theme=mode
    localStorage.setItem('ipon-theme',mode);set(!dark)
  }}>{dark?'☀':'☾'}</button>
}

export function Reset({auth,finish}){
  const [message,set]=useState('')
  const [busy,wait]=useState(false)
  return <article><h2>Choose a new password</h2>
    <form onSubmit={async e=>{
      e.preventDefault()
      const {password,repeat}=Object.fromEntries(new FormData(e.currentTarget))
      if(password!==repeat)return set('Passwords do not match.')
      wait(true)
      try{
        const {error}=await auth.updateUser({password})
        if(error)set(error.message)
        else finish()
      }catch(e){set(e.message)}finally{wait(false)}
    }}>
      <label>New password<input autoComplete="new-password" name="password" type="password" required minLength={8}/></label>
      <label>Confirm password<input autoComplete="new-password" name="repeat" type="password" required minLength={8}/></label>
      <button disabled={busy}>Update password</button><p role="status">{message}</p>
    </form></article>
}
