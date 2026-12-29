export async function alertReceipt(state,entry,env=process.env){
  const hook=env.DISCORD_RECEIPTS_WEBHOOK?.trim()
  const group=env.DISCORD_RECEIPTS_GROUP?.trim()
  if(!group||state.g?.code!==group||!/^https:\/\/discord\.com\/api\/webhooks\/\d+\/[\w-]+$/.test(hook))return
  const ref=JSON.parse(entry).ref.toUpperCase().replace(/[ -]/g,'')
  const payment=state.payments?.find(p=>p.payer===state.u.id&&p.status==='pending'&&p.ref===ref)
  if(!payment||!(/^[a-f0-9-]{36}$/i.test(payment.id)))return
  const response=await fetch(hook+'?wait=true',{
    method:'POST',headers:{'Content-Type':'application/json'},redirect:'error',
    signal:AbortSignal.timeout(4000),
    body:JSON.stringify({
      username:'IPON Receipts',allowed_mentions:{parse:[]},
      embeds:[{title:'Review payment in IPON',color:0xffca54,
        url:'https://ipon-system-seven.vercel.app/?review='+payment.id,
        description:'A receipt is ready for verification. Sign in as the group admin to review it.'}]
    })
  })
  if(!response.ok)throw Error('Discord receipt alert unavailable')
}
