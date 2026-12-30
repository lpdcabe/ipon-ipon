import {createHash} from 'node:crypto'
import express from 'express'
import {interactions,updateBoard} from '../discord.js'
import {waitUntil} from '@vercel/functions'
import {notifyMembers} from '../realtime.js'
import {alertReceipt} from '../receipt-alert.js'
import {createClient} from '@supabase/supabase-js'

const app=express()
const {SUPABASE_URL:url,SUPABASE_PUBLISHABLE_KEY:key}=process.env
const demo=!process.env.VERCEL && process.argv.includes('--demo')
if(!demo && (!url || !key || key.startsWith('sb_secret_') || !key.startsWith('sb_publishable_')))
  throw Error('Set SUPABASE_URL and a Supabase publishable key in .env. See README.md.')
let local
if(demo){
  local=await (await import('../local.js')).localDatabase(true)
  const [a,b]=local.users
  const {g}=await local.call(a.id,'create','Sunday Savers')
  await local.call(b.id,'join',g.code)
  await local.db.exec("update ipon.groups set starts=date_trunc('week', (now() at time zone 'Asia/Manila') + interval '1 day')::date-22")
}
app.post('/api/discord',express.raw({type:'application/json',limit:'256kb'}),interactions)
app.use('/api/submit',express.json({limit:'1250kb'}))
app.use('/api/payment',express.json({limit:'360kb'}))
app.use(express.json({limit:'4kb'}))
app.use('/api',(_,res,next)=>{res.set('Cache-Control','no-store');next()})
app.get('/api/config',(_,res)=>res.json(demo?{users:local.users}:{
  url,key,turnstileSiteKey:process.env.TURNSTILE_SITE_KEY?.trim()
}))
app.post('/api/:op',async(req,res)=>{
  const {op}=req.params
  let {entry=null,ticket=null}=req.body||{}
  const action=req.body?.action
  if(op==='payment'?!['read','publish','clear'].includes(action):!['state','create','join','draw','allow','remove','correct','departure','pause','restore','discord',
    'reroll','offer','accept','decline','cancel','schedule','free','aside','submit','approve','reject','receipt','share'].includes(op) ||
    (entry!==null && typeof entry!=='string') ||
    (ticket!==null && !Number.isInteger(ticket))) return res.sendStatus(400)
  if(op==='payment'&&entry!==null&&typeof entry!=='string')return res.sendStatus(400)
  const authorization=req.get('authorization')
  if(!authorization?.startsWith('Bearer ')) return res.sendStatus(401)
  if(op==='submit'){
    let proof
    try{proof=JSON.parse(entry)}catch{}
    if(!Array.isArray(proof?.items)||!proof.items.length||Number(proof.extra??0)!==0)
      return res.status(400).json({error:'Select unpaid tickets only. Extra deposits are disabled.'})
    delete proof.extra
    if(typeof proof?.image!=='string'||!proof.image.startsWith('data:image/jpeg;base64,/9j/'))
      return res.status(400).json({error:'Upload a receipt screenshot.'})
    // Use the existing unique receipt key for identical image detection.
    proof.ref=createHash('sha256').update(Buffer.from(proof.image.split(',')[1],'base64')).digest('hex').toUpperCase()
    entry=JSON.stringify(proof)
  }
  try{
    if(op==='share'&&demo)return res.status(400).json({error:'Discord sharing is disabled in demo mode.'})
    if(demo){
      const id=authorization.slice(7)
      if(!local.users.some(u=>u.id===id)) return res.sendStatus(401)
      return res.json(await local.call(id,op,entry,op==='payment'?action:ticket))
    }
    const client=createClient(url,key,{
      global:{headers:{Authorization:authorization}},
      auth:{persistSession:false,autoRefreshToken:false}
    })
    if(op==='share'){
      const {id,confirmed}=JSON.parse(entry)
      if(confirmed!==true||!(/^[a-f0-9-]{36}$/i.test(id)))return res.sendStatus(400)
      const state=await client.rpc('ipon_action',{op:'state'})
      if(!state.data?.adminEmails||!state.data.payments?.some(p=>p.id===id))
        return res.status(400).json({error:'Group admin access required.'})
      const receipt=await client.rpc('ipon_action',{op:'receipt',entry:JSON.stringify({id})})
      if(!receipt.data?.image)return res.status(400).json({error:'Receipt unavailable.'})
      const proof=JSON.stringify({id,shareReceipt:true,image:receipt.data.image})
      const sent=await alertReceipt(state.data,proof,process.env,'share').catch(()=>false)
      if(!sent)return res.status(502).json({error:'Delivery unconfirmed. Check #payment-receipts before retrying.'})
      return res.json({sent:true})
    }
    const {data,error,status}=op==='payment'?await client.rpc('ipon_payment',{op:action,entry}):await client.rpc('ipon_action',{op,entry,ticket})
    if(error) return res.status(status||500).json({error:error.code==='P0001'?error.message:
      op==='submit'?'Receipt upload failed. Check payment history before retrying. ('+(error.code||status)+')':'Check your session and database setup.'})
    if(['submit','approve','reject'].includes(op)){
      try{data.discordSent=Boolean(await alertReceipt(data,entry,process.env,op))}
      catch{data.discordSent=false;console.warn('Receipt saved but Discord notification failed.')}
    }
    if(op!=='state'&&op!=='payment'&&op!=='receipt'){
      if(process.env.DISCORD_BOT_TOKEN)waitUntil(updateBoard())
      try{await notifyMembers(data,url,key)}
      catch{console.warn('Refresh signal unavailable. Clients will sync on their next check.')}
    }
    res.json(data)
  }catch(e){
    res.status(400).json({error:e.code==='P0001'?e.message:'Unable to update savings.'})
  }
})
export default app
