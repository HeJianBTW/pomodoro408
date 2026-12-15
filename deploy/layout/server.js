const http = require('node:http')
const inspect = require('./inspect')
let busy = false

http.createServer(async (req,res)=>{
  if(req.url==='/health' && req.method==='GET') return res.end('ok')
  if(req.method!=='POST' || !['/draft','/final'].includes(req.url)) return res.writeHead(404).end()
  if(busy) return res.writeHead(503).end()
  busy=true
  const start=Date.now()
  const deadline=setTimeout(()=>{console.error('layout deadline exceeded');process.exit(1)},45000)
  try{
    const chunks=[]
    let size=0
    for await(const chunk of req){
      size+=chunk.length
      if(size>512*1024) return res.writeHead(413).end()
      chunks.push(chunk)
    }
    const html=Buffer.concat(chunks).toString('utf8')
    if(!html.includes('id="sumi-mobile-safety"') || !html.includes("default-src 'none'"))
      return res.writeHead(400).end()
    const report=await inspect(html,req.url==='/final')
    console.log(req.url,'checks',report.checks,'issues',report.issues.length,'ms',Date.now()-start)
    res.writeHead(200,{'Content-Type':'application/json'}).end(JSON.stringify(report))
  }catch(e){
    console.error('layout failed',e.name,e.message.split('\n')[0].slice(0,100))
    res.writeHead(500).end()
  }finally{
    clearTimeout(deadline)
    busy=false
  }
}).listen(8090,process.env.LAYOUT_BIND || '127.0.0.1')
