import React,{useState,useEffect,useRef} from 'react'
import {createRoot} from 'react-dom/client'
import {createClient} from '@supabase/supabase-js'
import machine from './machine.svg?raw'
import './style.css'

const peso=n=>'₱'+n.toLocaleString('en-US')
const date=t=>new Date(t).toLocaleDateString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium'})
const sum=ds=>ds.reduce((n,d)=>n+d.amount,0)
const saved=ds=>sum(ds.filter(d=>d.saved))
const Machine=()=> <div className="machine" dangerouslySetInnerHTML={{__html:machine}}/>
const config=await fetch('/api/config').then(r=>r.json())
const auth=config.users?null:createClient(config.url,config.key).auth

function Login(){
  const [login,toggle]=useState(true)
  const [message,set]=useState('')
  async function submit(e){
    e.preventDefault()
    const {email,password,name}=Object.fromEntries(new FormData(e.currentTarget))
    set('Please wait…')
    try{
      const {error}=login?await auth.signInWithPassword({email,password}):
        await auth.signUp({email,password,options:{data:{name},emailRedirectTo:location.origin}})
      set(error?.message||'Check your email to confirm your account.')
    }catch(e){set(e.message)}
  }
  return <section className="welcome"><article className="hero"><small>✦ THE SUNDAY RAFFLE</small>
    <h1>Draw weekly.<br/>Save together.</h1><Machine/><p>52 tickets · ₱20 to ₱1,040 · ₱27,560 goal</p></article>
    <article><h2>{login?'Welcome back':'Start saving'}</h2>
    <p>Use the email approved by your IPON admin. Confirm your email after registration.</p>
    <form onSubmit={submit}>
      {!login&&<label>Display name<input name="name" required maxLength={30}/></label>}
      <label>Email<input name="email" type="email" required/></label>
      <label>Password<input name="password" type="password" required minLength={8}/></label>
      <button>{login?'Sign in':'Create account →'}</button>
    </form><p role="status">{message}</p>
    <button className="plain" onClick={()=>{toggle(!login);set('')}}>{login?'Create an account':'Already registered? Sign in'}</button></article>
  </section>
}

function Groups({run}){
  return <><h2>Choose your group</h2><p>Join one group. Members can see each other’s draws and savings.</p>
    <section>{['create','join'].map(op=><article key={op}>
      <h3>{op==='create'?'Create a group':'Join friends'}</h3>
      <form onSubmit={e=>{e.preventDefault();run(op,{entry:e.currentTarget.entry.value})}}>
        <label>{op==='create'?'Group name':'Invite code'}<input name="entry" required maxLength={60}/></label>
        <button>{op==='create'?'Create group':'Join group'}</button>
      </form></article>)}</section></>
}
function Progress({total,max=27560}){
  return <><progress value={total} max={max}/><p>{peso(total)} of {peso(max)} saved</p></>
}
function History({draws,save}){
  return draws.length?[...draws].reverse().map(d=><div key={d.week} className="row">
    <div>Week {d.week} · {peso(d.amount)}<p>{d.saved?'Saved '+date(d.saved):'Drawn '+date(d.drawn)}</p></div>
    {d.saved?'✓ Saved':<button onClick={()=>save(d.week)}>Mark as saved</button>}
  </div>):<p>No draws yet.</p>
}
function Dashboard({state,run,busy}){
  const [page,show]=useState('Home')
  const {u,g,members,week}=state
  const ds=members.find(m=>m.id===u.id).draws
  const due=ds.filter(d=>!d.saved),left=week-ds.length,total=saved(ds)
  const invite=<p>Invite code <strong>{g.code}</strong></p>
  const save=ticket=>run('save',{ticket})
  const next=Date.parse(g.starts+'T00:00:00+08:00')+week*604800000
  return <>
    <small>{g.starts?'WEEK '+week+' / 52':'WAITING FOR MEMBERS'} · {u.name}</small>
    <h2>{g.title}</h2>
    <nav>{['Home','Tickets','History','Group'].map(t=><button key={t} className={page===t?'':'plain'} onClick={()=>show(t)}>{t}</button>)}</nav>
    {page==='Home'&&<section>
      <article className={'hero '+(busy==='draw'?'spin':'')}><Machine/>
        <h2>{left?left+' draw'+(left===1?'':'s')+' ready':!g.starts?'Invite a friend':week===52?'All tickets drawn':'Next draw · '+date(next)}</h2>
        {left>0?<button disabled={!!busy} onClick={()=>run('draw',{ticket:ds.length+1})}>Draw week {ds.length+1} ✦</button>:!g.starts&&invite}
        <p>Unlocks Sundays at midnight · Manila time</p>
      </article>
      <div><article className="mint"><small>MY SAVINGS</small><h1>{peso(total)}</h1>
        <Progress total={total}/><strong>{total===27560?'Challenge complete!':(52-ds.length)+' tickets left'}</strong></article>
        <article><h3>To save · {peso(sum(due))}</h3>{due.length?<History draws={due} save={save}/>:<p>No outstanding amounts.</p>}</article></div>
    </section>}
    {page==='History'&&<article><h2>My history</h2><History draws={ds} save={save}/></article>}
    {page==='Tickets'&&<article><h2>My 52 tickets</h2><p>White · Available / Yellow · Pending / Green · Saved</p>
      <div className="grid">{Array.from({length:52},(_,i)=>{
        const n=(i+1)*20,d=ds.find(x=>x.amount===n)
        return <div key={n} className={d?d.saved?'mint':'yellow':''}>{peso(n)}<br/>{d?'W'+d.week+(d.saved?' ✓':' …'):'—'}</div>
      })}</div></article>}
    {page==='Group'&&<article><h2>Group savings</h2>
      <Progress total={members.reduce((n,m)=>n+saved(m.draws),0)} max={members.length*27560}/>
      {week<52&&invite}
      {members.map(m=><details key={m.id}><summary>{m.name} · {peso(saved(m.draws))} saved · {m.draws.length} draws</summary>
        {m.draws.map(d=><p key={d.week}>Week {d.week} · {peso(d.amount)} · {d.saved?'Saved':'Pending'}</p>)}
      </details>)}</article>}
  </>
}
function Admin({emails,run,busy}){
  const [email,setEmail]=useState('')
  return <article className="admin"><details>
    <summary>Admin · Manage access ({emails.length})</summary>
    <p>Approved users sign up with their own password. Adding an email does not send a message or join a group.</p>
    <form onSubmit={async e=>{
      e.preventDefault()
      if(await run('allow',{entry:email}))setEmail('')
    }}>
      <label>User email<input type="email" value={email} maxLength={254} required onChange={e=>setEmail(e.target.value)}/></label>
      <button disabled={!!busy}>Add email</button>
    </form>
    {emails.map(address=><div className="row" key={address}>
      <span>{address}</span>
      <button disabled={!!busy} onClick={()=>{
        if(window.confirm('Remove IPON access for '+address+'? Savings records will remain.'))run('remove',{entry:address})
      }}>Remove</button>
    </div>)}
  </details></article>
}
function Account({id}){
  const [state,set]=useState(null),[busy,mark]=useState(''),[error,warn]=useState(''),[result,reveal]=useState(null)
  const lock=useRef(false),modal=useRef(null)
  async function run(op='state',payload={}){
    if(lock.current)return
    lock.current=true
    mark(op)
    try{
      const token=auth?(await auth.getSession()).data.session?.access_token:id
      const response=await fetch('/api/'+op,{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(payload)})
      const data=await response.json()
      if(!response.ok)throw Error(data.error||'Please sign in again.')
      if(op==='draw'){
        await new Promise(done=>setTimeout(done,1200))
        reveal(data.members.find(m=>m.id===id).draws.at(-1))
        modal.current?.showModal()
      }
      set(data);warn('');return true
    }catch(e){warn(e.message)}finally{lock.current=false;mark('')}
  }
  useEffect(()=>{
    run()
    const timer=setInterval(()=>{if(!document.hidden&&!modal.current?.open)run()},30000)
    return ()=>clearInterval(timer)
  },[])
  return <>
    {error&&<p role="alert">{error} <button className="copy" onClick={()=>run()}>Refresh</button></p>}
    {state?.adminEmails&&<Admin emails={state.adminEmails} run={run} busy={busy}/>}
    {!state?busy&&'Loading…':state.g?<Dashboard state={state} run={run} busy={busy}/>:<Groups run={run}/>}
    <dialog ref={modal}>{result&&<>
      <small>✦ WEEK {result.week} ✦</small><h1>{peso(result.amount)}</h1><p>Set this amount aside in your own savings.</p>
      <button onClick={()=>{modal.current.close();run('save',{ticket:result.week})}}>Mark as saved</button>
      <button className="plain" onClick={()=>modal.current.close()}>Save later</button>
    </>}</dialog>
  </>
}
function App(){
  const [id,setId]=useState(config.users?.[0].id)
  useEffect(()=>{
    if(!auth)return
    const {data}=auth.onAuthStateChange((event,session)=>setId(session?.user.id))
    return ()=>data.subscription.unsubscribe()
  },[])
  return <><header><strong><b>✳</b> ipon</strong>
    {config.users?<div>Demo · <select aria-label="Demo member" value={id} onChange={e=>setId(e.target.value)}>
      {config.users.map(u=><option key={u.id} value={u.id}>{u.name}</option>)}
    </select></div>:id&&<button className="copy" onClick={()=>auth.signOut()}>Sign out</button>}</header>
    <main>{id?<Account key={id} id={id}/>:<Login/>}</main></>
}
createRoot(document.getElementById('root')).render(<App/>)
