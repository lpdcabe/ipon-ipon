import {commands} from './discord.js'
const {DISCORD_APPLICATION_ID:app,DISCORD_GUILD_ID:guild,DISCORD_BOT_TOKEN:token}=process.env
if(![app,guild].every(id=>/^\d{17,20}$/.test(id))||!token)throw Error('Set Discord application ID, guild ID and bot token locally.')
const endpoint='https://discord.com/api/v10/applications/'+app+'/guilds/'+guild+'/commands'
async function request(options){
  for(let attempt=0;attempt<5;attempt++){
    const response=await fetch(endpoint,options)
    if(response.status!==429||attempt===4)return response
    const seconds=Number((await response.json()).retry_after)||5
    await new Promise(resolve=>setTimeout(resolve,seconds*1000+500))
  }
}
for(const command of commands){
  const response=await request({
    method:'POST',headers:{Authorization:'Bot '+token,'Content-Type':'application/json'},body:JSON.stringify(command)
  })
  if(!response.ok)throw Error('Registration failed for /'+command.name+' · HTTP '+response.status)
  console.log('Registered /'+command.name)
}
const result=await request({headers:{Authorization:'Bot '+token}})
if(!result.ok)throw Error('Verification failed · HTTP '+result.status)
const registered=await result.json()
for(const command of commands){
  if(!registered.some(item=>item.name===command.name&&item.type===1))throw Error('Missing /'+command.name)
}
console.log('Verified all '+commands.length+' guild commands')
