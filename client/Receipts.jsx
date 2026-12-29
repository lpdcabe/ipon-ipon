import React,{useState} from 'react'
import Payment,{prepare} from './Payment.jsx'

const money=n=>'₱'+n.toLocaleString('en-PH',{maximumFractionDigits:2})
export const pending=(state,id,week)=>state.payments?.some(p=>p.payer===id&&p.status==='pending'&&p.items.some(i=>i.week===week))

function Review({payment:p,run,busy}){
  const [image,setImage]=useState('')
  const [reason,setReason]=useState('')
  const [failed,setFailed]=useState(false)
  async function view(){
    const data=await run('receipt',{entry:JSON.stringify({id:p.id})})
    setFailed(!data?.image)
    setImage(data?.image||'')
  }
  async function decide(op){
    if(op==='approve'&&!confirm('Have you verified '+money(p.total)+' and reference '+p.ref+' in your bank transactions?'))return
    const ok=await run(op,{entry:JSON.stringify({id:p.id,reason})})
    setFailed(!ok)
    if(ok)setImage('')
  }
  return <>
    <button className="plain" disabled={busy} onClick={()=>image?setImage(''):view()}>{image?'Hide receipt':'View receipt'}</button>
    {failed&&<p role="alert">Could not complete review. Refresh and check the payment status.</p>}
    {image&&<><img src={image} alt="Submitted transfer receipt"/>
      {p.status==='pending'&&<>
        <p>Match the amount and reference against the incoming bank transfer before approving.</p>
        <button disabled={busy} onClick={()=>decide('approve')}>Approve {money(p.total)}</button>
        <label>Reason if rejecting<input maxLength={200} value={reason} onChange={e=>setReason(e.target.value)}/></label>
        <button className="plain" disabled={busy||!reason.trim()} onClick={()=>decide('reject')}>Reject payment</button>
      </>}
    </>}
  </>
}

export function Receipts({state,run,busy,client,initial,reviewId}){
  const {members,u,payments,adminEmails}=state
  const [chosen,choose]=useState(initial?[initial]:[])
  const [extra,setExtra]=useState('')
  const [ref,setRef]=useState('')
  const [image,setImage]=useState('')
  const [loading,load]=useState(false)
  const [message,say]=useState('')
  const unpaid=m=>m.draws.filter(d=>!d.saved&&!pending(state,m.id,d.week))
  const tickets=unpaid(members.find(m=>m.id===u.id))
  const items=tickets.filter(d=>chosen.some(c=>c.week===d.week&&c.amount===d.amount)).map(({week,amount})=>({week,amount}))
  const total=items.reduce((n,d)=>n+d.amount,0)+Number(extra)
  const disabled=Boolean(busy)||loading
  async function upload(e){
    const file=e.target.files[0]
    if(!file)return
    e.target.value=''
    load(true);setImage('');say('')
    try{setImage(await prepare(file,true))}catch(err){say(err.message)}finally{load(false)}
  }
  async function submit(e){
    e.preventDefault()
    if(!confirm('Submit proof of '+money(total)+'? Selected tickets will be locked during review.'))return
    load(true)
    const ok=await run('submit',{entry:JSON.stringify({items,extra:extra||0,ref,image})})
    load(false)
    if(!ok){say('Submission failed. Check the error above before retrying.');return}
    setImage('');setRef('');setExtra('');choose([])
    say('Submitted for review. Your savings will update after approval.')
  }
  const outstanding=tickets.reduce((n,d)=>n+d.amount,0)
  return <>
    {adminEmails&&payments&&<article className="ledger">
      <h2>Payment review · {payments.filter(p=>p.status==='pending').length} pending</h2>
      {members.map(m=>{
        const due=unpaid(m).reduce((n,d)=>n+d.amount,0)
        const waiting=payments.filter(p=>p.payer===m.id&&p.status==='pending').reduce((n,p)=>n+p.total,0)
        const paid=m.draws.reduce((n,d)=>n+(d.saved?d.amount:0),0)+(state.extras||[]).filter(x=>x.uid===m.id).reduce((n,x)=>n+x.amount,0)
        return <div className="row" key={m.id}><strong>{m.name}</strong><p>{money(due)} unpaid · {money(waiting)} pending · {money(paid)} saved</p></div>
      })}
      {payments.some(p=>p.status==='pending')&&<a href="#reviews">Review submissions ↓</a>}
    </article>}
    <section className="pay-flow">
      <Payment client={client} id={u.id} admin={!!adminEmails} due={money(outstanding)}/>
      <article><h2>Submit payment</h2>
        {!payments?<p>{adminEmails?'Run migration 011 in Supabase to enable receipt review.':'Payment review is awaiting admin setup.'}</p>:
        <form onSubmit={submit}>
          <p>Select tickets before transferring. Tickets under review are excluded.</p>
          {tickets.map(d=><label className="pick" key={d.week}>
            <input type="checkbox" checked={items.some(i=>i.week===d.week)} onChange={e=>choose(e.target.checked?[...items,d]:items.filter(i=>i.week!==d.week))}/>
            Week {d.week} · {money(d.amount)}
          </label>)}
          <label>Extra deposit (optional)<input type="number" min="0" max="1000000" step="0.01" placeholder="₱0" value={extra} onChange={e=>setExtra(e.target.value)}/></label>
          <h3 aria-live="polite">Transfer total · {money(total)}</h3>
          <label>Transfer reference<input required maxLength={80} value={ref} onChange={e=>setRef(e.target.value)} autoComplete="off"/></label>
          <label>Receipt screenshot<input disabled={disabled} type="file" accept="image/jpeg,image/png,image/webp" onChange={upload}/></label>
          <p>Keep the amount, date and reference visible. Hide unrelated balances and personal details. Only the admin can open your uploaded receipt.</p>
          {image&&<img src={image} alt="Receipt preview"/>}
          <button disabled={disabled||!image||!(total>0)||ref.replace(/[ -]/g,'').length<4}>Submit for approval</button>
          <p role="status">{message}</p>
        </form>}
      </article>
    </section>
    {payments&&<article className="ledger" id="reviews">
      <h2>{adminEmails?'Group payment history':'My payment history'}</h2>
      {!payments.length&&<p>No payments submitted yet.</p>}
      {payments.map(p=><div className="proof" key={p.id} id={'payment-'+p.id}>
        {p.id===reviewId&&<small>OPENED FROM DISCORD</small>}
        <div className="row"><strong>{members.find(m=>m.id===p.payer)?.name} · {money(p.total)}</strong>
          <span data-result={p.status}>{p.status}</span></div>
        <p>{new Date(p.submitted).toLocaleString()} · Ref {p.ref}</p>
        <p>{[...p.items.map(i=>'Week '+i.week+' · '+money(i.amount)),...(p.extra?['Extra · '+money(p.extra)]:[])].join(' / ')}</p>
        {p.reason&&<p>{p.reason} — Correct the details and resubmit above.</p>}
        {adminEmails&&<Review payment={p} run={run} busy={Boolean(busy)}/>}
      </div>)}
    </article>}
  </>
}
