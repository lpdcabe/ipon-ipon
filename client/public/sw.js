// Always fetch live balances and auth state. Never cache private responses.
self.addEventListener('fetch',event=>{
  if(event.request.mode==='navigate'){
    event.respondWith(fetch(event.request).catch(()=>new Response(
      '<meta name="viewport" content="width=device-width"><body style="background:#faf8f1;color:#231e40;font:18px system-ui;padding:10%"><h1>IPON</h1><p>You are offline. Reconnect to check your savings or draw a ticket.</p><a href="/">Try again</a>',
      {headers:{'Content-Type':'text/html; charset=utf-8'}}
    )))
  }
})
