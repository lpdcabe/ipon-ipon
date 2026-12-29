import PagedList from './PagedList.jsx'
import React,{useState} from 'react'
import Payment,{prepare} from './Payment.jsx'

const money=n=>'₱'+n.toLocaleString('en-PH',{maximumFractionDigits:2})
export const pending=(state,id,week)=>state.payments?.some(p=>p.payer===id&&p.status==='pending'&&p.items.some(i=>i.week===week))

function Review({payment:p,run,busy}){
  const [image,setImage]=useState('')
  const [reason,setReason]=useState('')
  const [failed,setFailed]=useState(false)
  const [delivery,setDelivery]=useState('')
  async function share(){
    if(!confirm('Post this screenshot, name, amount, weeks and status to everyone in #payment-receipts? Confirm the payer agreed and no sensitive details are visible. This creates a new message.'))return
    const result=await run('share',{entry:JSON.stringify({id:p.id,confirmed:true})})
    setDelivery(result?.sent?'Posted to Discord.':result?.failure||'Delivery unconfirmed. Check Discord before retrying.')
  }
  async function view(){
    const data=await run('receipt',{entry:JSON.stringify({id:p.id})})
    setFailed(!data?.image)
    setImage(data?.image||'')
  }
  async function decide(op){
    if(op==='approve'&&!confirm('Have you verified '+money(p.total)+' against the incoming transfer in your bank account?'))return
    const ok=await run(op,{entry:JSON.stringify({id:p.id,reason})})
    setFailed(!ok)
    if(ok)setImage('')
  }
  return <>
    <button className="plain" disabled={busy} onClick={()=>image?setImage(''):view()}>{image?'Hide receipt':'View receipt'}</button>
    {failed&&<p role="alert">Could not complete review. Refresh and check the payment status.</p>}
    {image&&<><img src={image} alt="Submitted transfer receipt"/>
      <button className="plain" disabled={busy||delivery==='Posted to Discord.'} onClick={share}>Share in Discord</button>
      <p role="status">{delivery}</p>
      {p.status==='pending'&&<>
        <p>Match the screenshot, date and amount against the incoming bank transfer before approving.</p>
        <button disabled={busy} onClick={()=>decide('approve')}>Approve {money(p.total)}</button>
        <label>Reason if rejecting<input maxLength={200} value={reason} onChange={e=>setReason(e.target.value)}/></label>
        <button className="plain" disabled={busy||!reason.trim()} onClick={()=>decide('reject')}>Reject payment</button>
      </>}
    </>}
  </>
}

export function Receipts({state,run,busy,client,initial,reviewId}){
  const {members,u,payments,adminEmails}=state
  const [firstPage,resetPage]=useState(0)
  const [chosen,choose]=useState(initial?[initial]:[])
  const [image,setImage]=useState('')
  const [loading,load]=useState(false)
  const [message,say]=useState('')
  const unpaid=m=>m.draws.filter(d=>!d.saved&&!pending(state,m.id,d.week))
  const tickets=unpaid(members.find(m=>m.id===u.id))
  const items=tickets.filter(d=>chosen.some(c=>c.week===d.week&&c.amount===d.amount)).map(({week,amount})=>({week,amount}))
  const total=items.reduce((n,d)=>n+d.amount,0)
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
    if(!confirm('Submit proof of '+money(total)+' and share this screenshot with everyone in #payment-receipts on Discord?'))return
    load(true)
    say('Submitting receipt…')
    const ok=await run('submit',{entry:JSON.stringify({items,image,shareReceipt:true})})
    load(false)
    if(!ok||ok.failure){say(ok?.failure||'IPON is busy. Please try again in a moment.');return}
    setImage('');choose([]);resetPage(n=>n+1)
    say((state.autoApproval?'Auto-approved. Your savings have been updated.':'Submitted for review. Your savings will update after approval.')+(ok==='direct'?' Discord delivery is unconfirmed.':''))
  }
  const outstanding=tickets.reduce((n,d)=>n+d.amount,0)
  return <>
    {adminEmails&&payments&&<article className="ledger">
      <h2>Payment review · {payments.filter(p=>p.status==='pending').length} pending</h2>
      {members.map(m=>{
        const due=unpaid(m).reduce((n,d)=>n+d.amount,0)
        const ready=unpaid(m).filter(d=>d.set_aside).reduce((n,d)=>n+d.amount,0)
        const waiting=payments.filter(p=>p.payer===m.id&&p.status==='pending').reduce((n,p)=>n+p.total,0)
        const paid=m.draws.reduce((n,d)=>n+(d.saved?d.amount:0),0)+(state.extras||[]).filter(x=>x.uid===m.id).reduce((n,x)=>n+x.amount,0)
        return <div className="row" key={m.id}><strong>{m.name}</strong><p>{money(due-ready)} drawn · {money(ready)} saved · {money(waiting)} pending · {money(paid)} paid</p></div>
      })}
      {payments.some(p=>p.status==='pending')&&<a href="#reviews" onClick={()=>resetPage(n=>n+1)}>Review submissions ↓</a>}
    </article>}
    <section className="pay-flow">
      <Payment client={client} id={u.id} admin={!!adminEmails} due={money(outstanding)}/>
      <article><h2>Submit payment</h2>
        {!payments?<p>{adminEmails?'Run migration 011 in Supabase to enable receipt review.':'Payment review is awaiting admin setup.'}</p>:
        !tickets.length?<p role="status">{message||"No unpaid tickets available. Check payment history for submissions under review."}</p>:
        <form onSubmit={submit}>
          <p>{state.autoApproval?'Submit your receipt after transferring. IPON marks the selected tickets paid immediately without checking your bank account.':'Select tickets to pay. Saved means set aside. Only approved payments count toward confirmed savings.'}</p>
          {tickets.map(d=><label className="pick" key={d.week}>
            <input type="checkbox" checked={items.some(i=>i.week===d.week)} onChange={e=>choose(e.target.checked?[...items,d]:items.filter(i=>i.week!==d.week))}/>
            Week {d.week} · {money(d.amount)} · {d.set_aside?'Saved · Ready to pay':'Drawn'}
          </label>)}
          <h3 aria-live="polite">Transfer total · {money(total)}</h3>
          <p><strong>Everyone in #payment-receipts on Discord can see your screenshot.</strong> Hide account numbers, phone numbers, references and balances before uploading. Keep the amount and date visible.</p>
          <label>Receipt screenshot<input disabled={disabled} type="file" accept="image/jpeg,image/png,image/webp" onChange={upload}/></label>
          {image&&<img src={image} alt="Receipt preview"/>}
          <button disabled={disabled||!image||!(total>0)}>{state.autoApproval?'Submit receipt and mark paid':'Submit for approval'}</button>
          <p role="status">{message}</p>
        </form>}
      </article>
    </section>
    {payments&&<article className="ledger" id="reviews">
      <h2>{adminEmails?'Group payment history':'My payment history'}</h2>
      {!payments.length&&<p>No payments submitted yet.</p>}
      <PagedList rows={payments} label="Payment history" initialIndex={payments.findIndex(p=>p.id===reviewId)} resetKey={firstPage}>
      {p=><div className="proof" key={p.id} id={'payment-'+p.id}>
        {p.id===reviewId&&<small>OPENED FROM DISCORD</small>}
        <div className="row"><strong>{members.find(m=>m.id===p.payer)?.name} · {money(p.total)}</strong>
          <span data-result={p.status}>{p.automatic?'Auto-approved':p.status}</span></div>
        <p>{new Date(p.submitted).toLocaleString()}</p>
        <p>{[...p.items.map(i=>'Week '+i.week+' · '+money(i.amount)),...(p.extra?['Extra · '+money(p.extra)]:[])].join(' / ')}</p>
        {p.reason&&<p>{p.reason} — Correct the details and resubmit above.</p>}
        {adminEmails&&<Review payment={p} run={run} busy={Boolean(busy)}/>}
      </div>}
      </PagedList>
    </article>}
  </>
}
