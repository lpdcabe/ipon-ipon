import React,{useEffect,useRef,useState} from 'react'
const days=['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday']
const zones={'Asia/Manila':'Manila','Asia/Ho_Chi_Minh':'Vietnam','Asia/Tokyo':'Tokyo',UTC:'UTC'}
const actions={start:'Start now',unlock:'Unlock next week',pause:'Pause raffle',resume:'Resume raffle',edit:'Schedule updated'}
export function drawTime(t,zone='Asia/Manila'){
  return new Date(t).toLocaleString('en-US',{timeZone:zone,month:'short',day:'numeric',year:'numeric',hour:'numeric',minute:'2-digit'})
}
export function timing(g){
  if(!g.raffle_zone)return 'Sundays at midnight · Manila time'
  return days[g.raffle_day]+'s at '+g.raffle_time.slice(0,5)+' · '+zones[g.raffle_zone]
}
export default function Settings({state,run,busy,error}){
  const [open,setOpen]=useState(false)
  return <>
    <button type="button" className="copy settings-open" onClick={()=>setOpen(true)}>
      <svg width="18" height="18" viewBox="0 0 24 24" stroke="currentColor" strokeWidth="2" fill="none" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M3 10h18M8 3v5m8-5v5M8 14h3m2 0h3M8 17h3"/></svg>
      Raffle settings
    </button>
    {open&&<Editor state={state} run={run} busy={busy} error={error} close={()=>setOpen(false)}/>}
  </>
}

function Editor({state,run,busy,error,close}){
  const modal=useRef(null)
  const [{g,week}]=useState(state)
  const [action,confirm]=useState(null)
  const [submitted,mark]=useState(false)
  const [form,set]=useState({start:g.starts,day:g.raffle_day,time:g.raffle_time.slice(0,5),zone:g.raffle_zone,advance:g.advance})
  const stale=g.revision!==state.g.revision||week!==state.week
  const waiting=!g.starts,ended=week===52
  const disabled=!!busy||stale
  const update=(key,value)=>set({...form,[key]:value})
  useEffect(()=>{modal.current.showModal()},[])
  async function apply(which){
    mark(true)
    if(await run('schedule',{entry:JSON.stringify({...(which==='edit'?form:{}),action:which,week,revision:g.revision})}))close()
  }
  const help={
    start:'Week 1 opens immediately for everyone. Later draws follow the saved weekly schedule.',
    unlock:'Week '+(week+1)+' opens immediately for everyone. The remaining dates stay the same.',
    pause:'New draws and reminders stop. The calendar keeps running and members can still save.',
    resume:'Members can draw again, including any weeks they missed during the pause.'
  }
  return <dialog className="settings" ref={modal} aria-labelledby="schedule-title" onCancel={e=>{e.preventDefault();if(action)confirm(null);else close()}} onClick={e=>{if(e.target===modal.current&&!busy)close()}}>
    <div className="settings-body">
      <div className="settings-heading"><div><small>ADMIN · {g.title}</small><h2 id="schedule-title">Raffle settings</h2></div>
        <button type="button" className="plain copy" aria-label="Close settings" onClick={close}>×</button></div>
      {stale?<p role="alert">This schedule has changed. Close and reopen settings to see the latest dates.</p>:
        waiting?<p>Invite a second member to schedule the first draw.</p>:
        action?<><h3>{actions[action]}?</h3><p>{help[action]} Unsaved edits will be discarded.</p>
          <div className="schedule-row"><button className="plain" onClick={()=>confirm(null)}>Back</button>
          <button disabled={disabled} onClick={()=>apply(action)}>{actions[action]}</button></div></>:
        <>
          <div className="schedule-summary"><small>{g.raffle_paused?'PAUSED':ended?'FINAL WEEK':'NEXT SCHEDULED DRAW'}</small>
            <strong>{ended?'52 of 52 weeks open':drawTime(g.opens[week],g.raffle_zone)}</strong>
            <span>{timing(g)}</span></div>
          {!ended&&<form onSubmit={e=>{e.preventDefault();apply('edit')}}>
            {!week&&<label>First draw date<input required type="date" value={form.start} onChange={e=>update('start',e.target.value)}/></label>}
            <div className="schedule-row">
              <label>Weekly draw day<select value={form.day} onChange={e=>update('day',Number(e.target.value))}>
                {days.map((day,i)=><option key={day} value={i}>{day}</option>)}
              </select></label>
              <label>Unlock time<input type="time" required value={form.time} onChange={e=>update('time',e.target.value)}/></label>
            </div>
            <label>Time zone<select value={form.zone} onChange={e=>update('zone',e.target.value)}>
              {Object.entries(zones).map(([key,label])=><option key={key} value={key}>{label} · {key.replaceAll('_',' ')}</option>)}
            </select></label>
            <label className="advance-toggle"><input type="checkbox" checked={form.advance} onChange={e=>update('advance',e.target.checked)}/>Allow draws one week ahead</label>
            <p>{week?'Opened weeks and existing tickets stay unchanged.':'Week 1 opens on the first draw date.'} Future draws open on {days[form.day]}s at {form.time} ({zones[form.zone]}).</p>
            <button disabled={disabled}>Save schedule</button>
          </form>}
          <div className="schedule-row quick">
            {!ended&&!g.raffle_paused&&<button disabled={disabled} onClick={()=>confirm(week?'unlock':'start')}>{week?'Unlock next week':'Start now'}</button>}
            {(!ended||g.raffle_paused)&&<button disabled={disabled} onClick={()=>confirm(g.raffle_paused?'resume':'pause')}>{g.raffle_paused?'Resume raffle':'Pause raffle'}</button>}
          </div>
          <details><summary>Schedule activity</summary>
            {state.activity?.length?state.activity.map(row=><p key={row.revision}><strong>{actions[row.action]}</strong> · {drawTime(row.changed,g.raffle_zone)}<br/>{days[row.settings.day]} · {row.settings.time.slice(0,5)} · {zones[row.settings.zone]} · Advance {row.settings.advance?'on':'off'}</p>):<p>No changes yet.</p>}
          </details>
        </>}
      {submitted&&error&&<p role="alert">{error}</p>}
    </div>
  </dialog>
}
