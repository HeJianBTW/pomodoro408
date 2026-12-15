const test=require('node:test')
const assert=require('node:assert/strict')
const inspect=require('./inspect')
const doc=content=>`<!doctype html><html><head><style>body{color:var(--foreground)}</style></head><body><main>${content}</main></body></html>`
const quiz=name=>'<section id="sumi-quiz">'+[1,2,3].map(i=>
  `<details name="${name || i}"><summary>问题 ${i}</summary><p>答案 ${i}</p></details>`).join('')+'</section>'

test('mobile themes, controls, disabled scripts',async()=>{
  const result=await inspect(doc('<h1>练习</h1>'+quiz('same')+'<script>document.body.remove()</script>'),true)
  assert.deepEqual(result,{checks:8,issues:[]})
})
test('reports overflow, clipping, overlap, SVG, contrast, non-exclusive answers',async()=>{
  const result=await inspect(doc(`
    <div style="display:flex;flex-wrap:wrap;width:160px"><span style="width:120px">A</span><span>→</span><span style="width:100px">B</span></div>
    <div style="width:480px">wide</div>
    <div style="height:10px;overflow:hidden">cut</div>
    <div style="color:#111214">dark</div>
    <svg viewBox="0 0 200 80"><text x="180" y="30">outside</text><text x="182" y="30">overlap</text></svg>
    ${quiz('')}`),true)
  const all=result.issues.join(' ')
  for(const msg of ['横向溢出','箭头','截断','重叠','SVG越界','对比度','互斥'])assert.ok(all.includes(msg),msg+all)
})
