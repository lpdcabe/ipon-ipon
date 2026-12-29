export async function alertReceipt(state,entry,env=process.env,op='submit'){
  const hook=env.DISCORD_RECEIPTS_WEBHOOK?.trim()
  const group=env.DISCORD_RECEIPTS_GROUP?.trim()
  if(!group||state.g?.code!==group||!/^https:\/\/discord\.com\/api\/webhooks\/\d+\/[\w-]+$/.test(hook))return
  const input=JSON.parse(entry)
  if(op==='share'&&!state.adminEmails)return
  const status=op==='share'?state.payments?.find(p=>p.id===input.id)?.status:{submit:state.autoApproval?'approved':'pending',approve:'approved',reject:'rejected'}[op]
  const payment=state.payments?.find(p=>p.status===status&&(op==='submit'
    ?p.payer===state.u.id&&p.ref===input.ref.toUpperCase().replace(/[ -]/g,'')
    :p.id===input.id))
  if(!payment||!(/^[a-f0-9-]{36}$/i.test(payment.id)))return
  const member=state.members.find(m=>m.id===payment.payer)
  if(!member)return
  const name=member.name.replace(/[^\p{L}\p{M}\p{N} .'-]/gu,'').trim().slice(0,80)||'Member'
  const weeks=payment.items.map(i=>i.week).join(', ')
  const embed={
    title:payment.automatic?'Payment auto-approved':{pending:'Payment pending review',approved:'Payment approved',rejected:'Payment rejected'}[status],
    color:{pending:0xffca54,approved:0x26b580,rejected:0xe05c67}[status],
    fields:[
      {name:'Member',value:name,inline:true},
      {name:'Amount',value:'₱'+payment.total.toLocaleString('en-PH'),inline:true},
      {name:payment.items.length>1?'Weeks':'Week',value:weeks||'Previous deposit',inline:true}
    ]
  }
  const payload={username:'IPON Receipts',allowed_mentions:{parse:[]},embeds:[embed]}
  const body=new FormData()
  if(op==='submit'||op==='share'){
    embed.url='https://ipon-system-seven.vercel.app/?review='+payment.id
    if(input.shareReceipt===true){
      const file=new Blob([Buffer.from(input.image.split(',')[1],'base64')],{type:'image/jpeg'})
      body.append('files[0]',file,'receipt.jpg')
      embed.image={url:'attachment://receipt.jpg'}
    }
  }
  body.append('payload_json',JSON.stringify(payload))
  const response=await fetch(hook+'?wait=true',{
    method:'POST',redirect:'error',signal:AbortSignal.timeout(7000),body
  })
  if(!response.ok)throw Error('Discord receipt alert unavailable')
  if(embed.image){
    const message=await response.json()
    if(!message.attachments?.some(a=>a.filename==='receipt.jpg')&&!message.embeds?.some(e=>e.image?.url))
      throw Error('Attachment missing')
  }
  return true
}
