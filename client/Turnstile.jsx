import React,{useEffect,useRef,useState} from 'react'

let loading
function load(){
  if(window.turnstile)return Promise.resolve(window.turnstile)
  if(!loading)loading=new Promise((resolve,reject)=>{
    const script=document.createElement('script')
    script.src='https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
    script.async=true
    script.onload=()=>resolve(window.turnstile)
    script.onerror=()=>{
      loading=null
      script.remove()
      reject(new Error('Turnstile unavailable'))
    }
    document.head.appendChild(script)
  })
  return loading
}

export default function Turnstile({sitekey,verify}){
  const container=useRef(null)
  const [retry,refresh]=useState(0)
  const [failed,fail]=useState(false)
  useEffect(()=>{
    let active=true,widget
    function error(){
      if(active){verify('');fail(true)}
    }
    const timeout=setTimeout(error,18000)
    load().then(api=>{
      if(!active)return
      widget=api.render(container.current,{
        sitekey,
        theme:document.documentElement.dataset.theme==='dark'?'dark':'light',
        size:container.current.clientWidth<310?'compact':'flexible',
        callback:token=>{
          if(active){clearTimeout(timeout);fail(false);verify(token)}
        },
        'before-interactive-callback':()=>clearTimeout(timeout),
        'expired-callback':()=>{if(active)verify('')},
        'error-callback':error,
        'timeout-callback':error
      })
    }).catch(error)
    return ()=>{
      active=false
      clearTimeout(timeout)
      if(widget!=null)window.turnstile.remove(widget)
    }
  },[sitekey,verify,retry])
  return <div style={{marginBlock:16}}>
    <div ref={container}/>
    {failed&&<div role="alert">
      <p>Verification could not finish. Check your connection or allow challenges.cloudflare.com.</p>
      <button type="button" className="copy" onClick={()=>{fail(false);refresh(n=>n+1)}}>Retry verification</button>
    </div>}
  </div>
}
