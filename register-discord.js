import {commands} from './discord.js'
const {DISCORD_APPLICATION_ID:app,DISCORD_GUILD_ID:guild,DISCORD_BOT_TOKEN:token}=process.env
if(![app,guild].every(id=>/^\d{17,20}$/.test(id))||!token)throw Error('Set Discord application ID, guild ID and bot token locally.')
for(const command of commands){
  const response=await fetch('https://discord.com/api/v10/applications/'+app+'/guilds/'+guild+'/commands',{
    method:'POST',headers:{Authorization:'Bot '+token,'Content-Type':'application/json'},body:JSON.stringify(command)
  })
  if(!response.ok)throw Error('Registration failed for /'+command.name+' · HTTP '+response.status)
  console.log('Registered /'+command.name)
}
