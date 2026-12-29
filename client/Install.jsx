import React,{useEffect,useState} from 'react'
let prompt
window.addEventListener('beforeinstallprompt',event=>{
  event.preventDefault()
  prompt=event
})
if(import.meta.env.PROD && 'serviceWorker' in navigator)
  navigator.serviceWorker.register('/sw.js').catch(()=>{})

export function Install(){
  const [installed,set]=useState(matchMedia('(display-mode: standalone)').matches||navigator.standalone)
  useEffect(()=>{
    const done=()=>set(true)
    window.addEventListener('appinstalled',done)
    return ()=>window.removeEventListener('appinstalled',done)
  },[])
  if(installed)return null
  return <button className="copy plain" onClick={async()=>{
    if(prompt){await prompt.prompt();prompt=null}
    else alert('On iPhone or iPad, open IPON in Safari and choose Share → Add to Home Screen. On Android or desktop, choose Install app or Add to Home screen in the browser menu.')
  }}>Install</button>
}
