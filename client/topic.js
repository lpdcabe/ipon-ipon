// This topic is only a wake-up signal. Never publish account or financial data.
export async function refreshTopic(id){
  const input=new TextEncoder().encode('ipon:refresh:'+id)
  const digest=await crypto.subtle.digest('SHA-256',input)
  return 'ipon-'+Array.from(new Uint8Array(digest),n=>n.toString(16).padStart(2,'0')).join('')
}
