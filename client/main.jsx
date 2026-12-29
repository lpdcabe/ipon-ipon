import PagedList from './PagedList.jsx'
import {Receipts,pending as reviewing} from './Receipts.jsx'
import Settings,{drawTime,timing} from './Settings.jsx'
import {TicketActions,Changes} from './TicketActions.jsx'
import React,{useState,useEffect,useRef} from 'react'
import {createRoot} from 'react-dom/client'
import {createClient} from '@supabase/supabase-js'
import machine from './machine.svg?raw'
import {Raffle,Sound,startDraw,drawDuration} from './Raffle.jsx'
import {Install} from './Install.jsx'
import Turnstile from './Turnstile.jsx'
import {useLiveUpdates} from './useLiveUpdates.js'
import {schedule} from './calendar.js'
import {Countdown,ExtrasList,Insights,Management,Reset,Theme,total as sumMoney} from './Features.jsx'
import './style.css'
document.documentElement.dataset.theme=localStorage.getItem('ipon-theme')||'light'
const recoveryLink=new URLSearchParams(location.hash.slice(1)).get('type')==='recovery'
const reviewParam=new URLSearchParams(location.search).get('review')
const payLink=new URLSearchParams(location.search).get('tab')==='pay'
if(payLink){
  try{sessionStorage.setItem('ipon:pay','1')}catch{}
}
if(/^[a-f0-9-]{36}$/i.test(reviewParam)){
  try{sessionStorage.setItem('ipon:review',reviewParam)}catch{}
}
const authFailed=[location.hash,location.search].some(part=>new URLSearchParams(part.slice(1)).has('error'))

const peso=n=>'₱'+n.toLocaleString('en-US')
const date=t=>new Date(t).toLocaleDateString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium'})
const sum=ds=>ds.reduce((n,d)=>n+d.amount,0)
const saved=ds=>sum(ds.filter(d=>d.saved))
const Machine=()=> <div className="machine" dangerouslySetInnerHTML={{__html:machine}}/>
const config=await fetch('/api/config').then(r=>r.json())
const client=config.users?null:createClient(config.url,config.key)
const auth=client?.auth

function Login(){
  const [captchaToken,verify]=useState('')
  const [attempt,resetWidget]=useState(0)
  const blocked=Boolean(config.turnstileSiteKey&&!captchaToken)
  const [forgot,recover]=useState(false)
  const [login,toggle]=useState(true)
  const [message,set]=useState(authFailed?'Sign-in was cancelled or failed. Please try again.':'')
  const [busy,wait]=useState(false)
  async function google(){
    if(busy)return
    wait(true)
    set('Checking Google sign-in…')
    try{
      const response=await fetch(config.url+'/auth/v1/settings',{
        headers:{apikey:config.key},cache:'no-store',signal:AbortSignal.timeout(10000)
      })
      if(!response.ok)throw new Error()
      if(!(await response.json()).external?.google){
        set('Google sign-in is awaiting admin setup. You can still sign in with your password.')
        return
      }
      const {error}=await auth.signInWithOAuth({
        provider:'google',
        options:{redirectTo:location.origin+'/',queryParams:{prompt:'select_account'}}
      })
      if(error)throw error
      set('Opening Google…')
    }catch{
      set('Unable to open Google sign-in. Please try again.')
    }finally{wait(false)}
  }
  async function submit(e){
    e.preventDefault()
    if(busy||blocked)return
    wait(true)
    const {email,password,name}=Object.fromEntries(new FormData(e.currentTarget))
    set('Please wait…')
    try{
      if(forgot){
        const {error}=await auth.resetPasswordForEmail(email,{redirectTo:location.origin+'/',captchaToken:captchaToken||undefined})
        set(error?.message||'If the account exists, check your email for the reset link.')
        return
      }
      const options={captchaToken:captchaToken||undefined}
      const {error}=login?await auth.signInWithPassword({email,password,options}):
        await auth.signUp({email,password,options:{...options,data:{name},emailRedirectTo:location.origin}})
      set(error?.message||'Check your email to confirm your account.')
    }catch(e){set(e.message)}finally{
      verify('')
      resetWidget(n=>n+1)
      wait(false)
    }
  }
  return <section className="welcome"><article className="hero"><small>✦ THE WEEKLY RAFFLE</small>
    <h1>Draw weekly.<br/>Save together.</h1><Machine/><p>52 tickets · ₱20 to ₱1,040 · ₱27,560 goal</p></article>
    <article><h2>{forgot?'Reset password':login?'Welcome back':'Start saving'}</h2>
    <p>Use the email approved by your IPON admin.</p>
    {!forgot&&<>
      <button type="button" className="google" disabled={busy} onClick={google}>
        <svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24">
          <path fill="#4285F4" d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92a5.06 5.06 0 0 1-2.2 3.32v2.76h3.57c2.09-1.92 3.27-4.75 3.27-8.09Z"/>
          <path fill="#34A853" d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.76c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84A11 11 0 0 0 12 23Z"/>
          <path fill="#FBBC05" d="M5.84 14.11a6.6 6.6 0 0 1 0-4.22V7.05H2.18a11 11 0 0 0 0 9.9Z"/>
          <path fill="#EA4335" d="M12 5.36c1.62 0 3.06.56 4.2 1.64l3.15-3.15A10.56 10.56 0 0 0 12 1a11 11 0 0 0-9.82 6.05l3.66 2.84C6.71 7.29 9.14 5.36 12 5.36Z"/>
        </svg>Continue with Google
      </button>
      <div className="auth-divider">or use email</div>
    </>}
    <p role="status">{message}</p>
    <form onSubmit={submit}>
      {!login&&<label>Display name<input name="name" required maxLength={30}/></label>}
      <label>Email<input name="email" type="email" required/></label>
      {!forgot&&<label>Password<input name="password" type="password" required minLength={8}/></label>}
      {config.turnstileSiteKey&&<Turnstile key={attempt} sitekey={config.turnstileSiteKey} verify={verify}/>}
      <button disabled={busy||blocked}>{forgot?'Send reset link':login?'Sign in':'Create account →'}</button>
    </form>
    {login&&<button className="plain" onClick={()=>{recover(!forgot);set('')}}>{forgot?'Back to sign in':'Forgot password?'}</button>}
    {!forgot&&<button className="plain" onClick={()=>{toggle(!login);set('')}}>{login?'Create an account':'Already registered? Sign in'}</button>}</article>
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
  return <><progress value={total} max={max}/><p>{peso(total)} of {peso(max)} in confirmed tickets</p></>
}
function History({draws,save,game}){
  return draws.length?<PagedList label="Weekly tickets" rows={[...draws].reverse()}>{d=><div key={d.week} className="weekly-ticket"><div className="row">
    <div>Week {d.week} · {peso(d.amount)}<p>{d.saved?'Paid '+date(d.saved):d.set_aside?'Saved '+date(d.set_aside):'Drawn '+date(d.drawn)}</p></div>
    {d.saved?'Paid':reviewing(game.state,game.state.u.id,d.week)?'Pending review':<div className="ticket-pay">
      {game.state.asideEnabled&&!d.set_aside&&<button className="plain" disabled={game.busy} onClick={()=>game.run('aside',{ticket:d.week,entry:String(d.amount)})}>Mark as saved</button>}
      <button disabled={game.busy} onClick={()=>save(d)}>Pay ticket</button>
    </div>}
  </div><TicketActions draw={d} game={game}/></div>}</PagedList>:<p>No draws yet.</p>
}
const tabs=['Home','Tickets','Calendar','History','Group','Pay Here']
function Dashboard({state,run,busy,result,close}){
  const [selection,select]=useState(null)
  const {u,g,members,week}=state
  const tabKey='ipon:tab:'+u.id+':'+g.code
  const [reviewId]=useState(()=>{
    let id=reviewParam
    try{id=id||sessionStorage.getItem('ipon:review')}catch{}
    return state.adminEmails&&state.payments?.some(p=>p.id===id)?id:null
  })
  useEffect(()=>{
    try{
      sessionStorage.removeItem('ipon:review')
      if(reviewId||payLink||sessionStorage.getItem('ipon:pay'))sessionStorage.setItem(tabKey,'Pay Here')
      sessionStorage.removeItem('ipon:pay')
    }catch{}
    const address=new URL(location.href)
    if(address.searchParams.has('review')||payLink){
      if(payLink)address.searchParams.delete('tab')
      address.searchParams.delete('review')
      window.history.replaceState(window.history.state,'',address)
    }
    if(reviewId)document.getElementById('payment-'+reviewId)?.scrollIntoView({block:'center'})
  },[reviewId,tabKey])
  const [page,setPage]=useState(()=>{
    if(reviewId||payLink)return 'Pay Here'
    try{
      if(sessionStorage.getItem('ipon:pay'))return 'Pay Here'
      const savedTab=sessionStorage.getItem(tabKey)
      if(tabs.includes(savedTab))return savedTab
    }catch{}
    return 'Home'
  })
  function show(tab){
    setPage(tab)
    try{sessionStorage.setItem(tabKey,tab)}catch{}
  }
  const me=members.find(m=>m.id===u.id)
  const ds=me.draws
  const {weeks,current,best}=schedule(g.starts,ds,week,g.opens,state.available)
  const groupTickets=members.reduce((n,m)=>n+saved(m.draws),0)
  const groupExtras=sumMoney(state.extras||[])
  const groupTotal=groupTickets+groupExtras
  const extras=(state.extras||[]).filter(d=>d.uid===u.id)
  const due=ds.filter(d=>!d.saved),left=Math.max(0,(state.available??week)-ds.length),total=saved(ds)
  const invite=<p>Invite code <strong>{g.code}</strong></p>
  const game={state,run,ds,busy:Boolean(busy)}
  const save=d=>{select(d);show('Pay Here')}
  const next=g.opens?.[ds.length+(g.advance&&week>0? -1:0)]??Date.parse(g.starts+'T00:00:00+08:00')+week*604800000
  return <>
    <Countdown g={g}/>
    {state.adminEmails&&page!=='Pay Here'&&state.payments?.some(p=>p.status==='pending')&&
      <button className="plain" onClick={()=>save(null)}>Review pending payments ({state.payments.filter(p=>p.status==='pending').length})</button>}
    {result&&<Raffle draw={result} close={close} save={()=>{close();save(result)}}/>}
    <div className="dashboard-head">
      <div><small>{g.starts?'WEEK '+week+' / 52':'WAITING FOR MEMBERS'} · {u.name}</small>
        <h2>{g.title}</h2></div>
      <nav aria-label="Challenge">{tabs.map(t=><button key={t} aria-current={page===t?'page':undefined} className={page===t?'':'plain'} onClick={()=>{select(null);show(t)}}>{t}</button>)}</nav>
    </div>
    {page==='Pay Here'&&<Receipts reviewId={reviewId} client={client} state={state} run={run} busy={busy} initial={selection}/>}
    {page==='Home'&&<section className="dashboard">
      <article className="hero"><Machine/>
        <h2>{g.raffle_paused?'Raffle paused':left?left+' draw'+(left===1?'':'s')+' ready':!g.starts?'Invite a friend':ds.length===52?'All tickets drawn':'Next draw · '+drawTime(next,g.raffle_zone)}</h2>
        {left>0?<button disabled={!!busy} onClick={()=>run('draw',{ticket:ds.length+1})}>Draw week {ds.length+1} ✦</button>:!g.starts&&invite}
        <p>{g.raffle_paused?'Existing deposits can still be saved.':timing(g)}{g.advance&&!g.raffle_paused?' · One week ahead allowed':''}</p>
      </article>
      <div><article className="mint">
        <div className="balances">
          <div><small>MY CONFIRMED SAVINGS</small><h1>{peso(total+sumMoney(extras))}</h1>
            <Progress total={total}/>
          </div>
          <div><small>CONFIRMED GROUP SAVINGS</small><h2 aria-live="polite">{peso(groupTotal)}</h2>
            <Progress total={groupTickets} max={members.length*27560}/>
          </div>
        </div>
        {state.asideEnabled&&<p>Saved and ready to pay · {peso(sum(due.filter(d=>d.set_aside&&!reviewing(state,u.id,d.week))))}</p>}
        {groupExtras>0&&<p>Extra deposits included: You {peso(sumMoney(extras))} / Group {peso(groupExtras)}</p>}
        <strong>{total===27560?'Challenge complete!':(52-ds.length)+' tickets left'}</strong><p>🔥 {current} week streak · Best {best}</p></article>
        <article><h3>To pay · {peso(sum(due.filter(d=>!reviewing(state,u.id,d.week))))}</h3>{state.rerollsLeft!=null&&<p>{state.rerollsLeft} of 2 rerolls left. Resets on the first of each month in Manila. Swaps are free.</p>}{due.length?<History game={game} draws={due} save={save}/>:<p>No outstanding amounts.</p>}</article></div>
    </section>}
    {page==='Home'&&<Insights draws={ds} extras={extras} best={best} awards={state.badges}/>}
    {page==='Calendar'&&<article><h2>Savings calendar</h2>
      <strong>🔥 {current} week streak · Best {best}</strong>
      <p>Mark a ticket saved or pay before the next draw to continue your streak. Late deposits still count toward your goal.</p>
      {!g.starts?<p>Dates appear when a second member joins.</p>:
        <div className="grid calendar">{weeks.map(w=><div key={w.no} data-status={w.status} aria-current={w.no===week?'date':undefined}>
          <small>WEEK {w.no}</small><br/>{drawTime(w.time,g.raffle_zone)}<br/>
          {w.amount?peso(w.amount):'?'}<br/><strong>{reviewing(state,u.id,w.no)?'Pending review':w.status}</strong>
        </div>)}</div>}
    </article>}
    {page==='History'&&<article><h2>My history</h2><Changes state={state}/><ExtrasList items={extras}/><h3>Weekly tickets</h3><History game={game} draws={ds} save={save}/></article>}
    {page==='Tickets'&&<article><h2>My 52 tickets</h2><p>White · Available / Yellow · Unpaid / Green · Paid</p>
      <div className="grid">{Array.from({length:52},(_,i)=>{
        const n=(i+1)*20,d=ds.find(x=>x.amount===n)
        return <div key={n} className={d?d.saved?'mint':'yellow':''}>{peso(n)}<br/>{d?'W'+d.week+(d.saved?' ✓':' …'):'—'}</div>
      })}</div></article>}
    {page==='Group'&&<article><h2>Group savings</h2>
      <h3>{peso(groupTotal)}{groupExtras>0&&' including '+peso(groupExtras)+' extra'}</h3>
      <Progress total={groupTickets} max={members.length*27560}/>
      {week<52&&invite}
      {members.map(m=><details key={m.id}><summary>{m.name} · {peso(saved(m.draws))} paid · {m.draws.length} draws</summary>
        {state.features&&<ExtrasList items={state.extras.filter(e=>e.uid===m.id)}/>}
        {m.draws.map(d=>{
          const free=state.freeDraws?.find(r=>r.member_id===m.id&&r.week===d.week)
          return <div className="row" key={d.week}>
            <div>Week {d.week} · {peso(d.amount)} · {d.saved?'Paid':reviewing(state,m.id,d.week)?'Pending review':d.set_aside?'Saved · Ready to pay':'Drawn'}
              {free&&<p>Free reroll · {peso(free.previous)} → {peso(free.replacement)}</p>}
            </div>
            {state.adminEmails&&state.freeDraws&&!free&&!reviewing(state,m.id,d.week)&&!d.saved&&m.draws.length<52&&
              <button disabled={!!busy} onClick={()=>{
                if(confirm('Replace '+m.name+'’s week '+d.week+' ticket of '+peso(d.amount)+' now? This one-time free reroll posts to Discord and leaves their monthly allowance unchanged.'))
                  run('free',{ticket:d.week,entry:JSON.stringify({uid:m.id,amount:d.amount})})
              }}>Free reroll</button>}
          </div>
        })}
      </details>)}</article>}
  </>
}
function Admin({emails,run,busy}){
  const [email,setEmail]=useState('')
  return <article className="admin"><details>
    <summary>Admin · Manage access ({emails.length})</summary>
    <button className="preview" disabled={!!busy} onClick={()=>run('preview')}>🎰 Preview raffle</button>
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
  const lock=useRef(false),pending=useRef(false),version=useRef(0),reading=useRef(false)
  const [stale,setStale]=useState(false)
  const live=useLiveUpdates(client,id,()=>run('state',{},true))
  function close(){reveal(null)}
  function flush(){
    if(pending.current&&!lock.current&&!reading.current){
      pending.current=false
      run('state',{},true)
    }
  }
  async function run(op='state',payload={},background=false){
    if(lock.current||(background&&reading.current)){
      if(background)pending.current=true
      return
    }
    if(background)reading.current=true
    else{lock.current=true;mark(op);if(reading.current)pending.current=true}
    const request=++version.current
    const rolling=op==='preview'||op==='draw'||op==='reroll'
    try{
      const started=rolling?startDraw():0
      if(rolling){
        reveal({preview:op==='preview',week:payload.ticket})
      }
      if(op==='preview'){
        await new Promise(done=>setTimeout(done,drawDuration()))
        reveal({preview:true,amount:20*(1+Math.floor(Math.random()*52))})
        return true
      }
      const token=auth?(await auth.getSession()).data.session?.access_token:id
      const response=await fetch('/api/'+op,{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(payload),signal:background?AbortSignal.timeout(10000):op==='submit'?AbortSignal.timeout(20000):undefined}).catch(err=>{
        if(op==='submit'&&client)return null
        throw err
      })
      let data=response?await response.json().catch(()=>null):null
      if(request!==version.current)return
      let direct=false
      if(op==='submit'&&client&&(!response||response.status===413||response.status>=500||(!data&&![401,403].includes(response.status)))){
        const proof=JSON.parse(payload.entry)
        const bytes=Uint8Array.from(atob(proof.image.split(',')[1]),c=>c.charCodeAt(0))
        const digest=await crypto.subtle.digest('SHA-256',bytes)
        proof.ref=Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('').toUpperCase()
        const result=await client.rpc('ipon_action',{op:'submit',entry:JSON.stringify(proof),ticket:null})
        if(result.error){
          if(result.error.message==='This transfer reference has already been submitted.')throw Error('This screenshot was already submitted. Check payment history before retrying.')
          if(result.error.code==='P0001')throw Error(result.error.message)
          throw Error('Could not verify the upload. Check payment history before retrying. '+(result.error.code||''))
        }
        direct=true
        data=result.data
      }
      if(!direct&&!response.ok){
        if(response.status<500&&(op==='state'||[401,403].includes(response.status))){
          set(null);close();warn(data?.error||'Please sign in again.');return
        }
        if(op==='submit'&&data?.error==='This transfer reference has already been submitted.')throw Error('This screenshot has already been submitted.')
        throw Error(data?.error||'Could not refresh IPON.')
      }
      if(op==='receipt'||op==='share')return data
      if(!data?.u)throw Error('Invalid account response.')
      if(!client&&op!=='state'&&'BroadcastChannel' in window){
        const channel=new BroadcastChannel('ipon-demo')
        channel.postMessage('refresh');channel.close()
      }
      if(op==='draw'||op==='reroll'){
        await new Promise(done=>setTimeout(done,Math.max(0,started+drawDuration()-performance.now())))
        reveal(data.members.find(m=>m.id===id).draws.find(d=>d.week===payload.ticket))

      }
      set(data);setStale(false);warn('');return direct||op==='submit'&&data.discordSent===false?'direct':true
    }catch(e){
      if(request!==version.current)return
      if(rolling)close()
      if(op==='submit'||op==='share')return {failure:e.message}
      if(background)setStale(true)
      else warn(e.message)
    }finally{
      if(background)reading.current=false
      else{lock.current=false;mark('')}
      flush()
    }
  }
  return <>
    <div className="dashboard-tools">
    {state?.adminEmails&&state.g?.raffle_zone&&<Settings state={state} run={run} busy={busy} error={error}/>}
    <div className="sync" role="status" data-live={live&&!stale}>
      {stale?'Sync interrupted · Retrying':!state&&!error?'Connecting…':live?'Live updates':'Periodic updates'}
    </div></div>
    {error&&<p role="alert">{error} <button className="copy" onClick={()=>run()}>Refresh</button></p>}
    {state?.adminEmails&&<Admin emails={state.adminEmails} run={run} busy={busy}/>}
    {state?.directory&&<Management state={state} run={run} busy={busy}/>}
    {!state?busy&&'Loading…':state.g?<Dashboard result={result} close={close} key={state.g.code} state={state} run={run} busy={busy}/>:<Groups run={run}/>}

  </>
}
function App(){
  const [reset,recover]=useState(recoveryLink)
  const [notice,notify]=useState('')
  const [id,setId]=useState(config.users?.[0].id)
  useEffect(()=>{
    if(!auth)return
    const {data}=auth.onAuthStateChange((event,session)=>{
      if(event==='PASSWORD_RECOVERY')recover(true)
      if(event==='SIGNED_OUT'){recover(false);notify('')}
      setId(session?.user.id)
    })
    return ()=>data.subscription.unsubscribe()
  },[])
  return <><header><strong><b>✳</b> ipon</strong>
    <div className="tools"><Install/><Theme/><Sound/>
    {config.users?<div>Demo · <select aria-label="Demo member" value={id} onChange={e=>setId(e.target.value)}>
      {config.users.map(u=><option key={u.id} value={u.id}>{u.name}</option>)}
    </select></div>:id&&<button className="copy" onClick={()=>auth.signOut()}>Sign out</button>}</div></header>
    <main>{notice&&<p role="status">{notice}</p>}
      {id&&reset?<Reset auth={auth} finish={()=>{recover(false);notify('Password updated.')}}/>:id?<Account key={id} id={id}/>:<Login/>}
    </main></>
}
createRoot(document.getElementById('root')).render(<App/>)
