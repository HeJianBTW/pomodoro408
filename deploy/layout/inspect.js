const {chromium} = require('playwright-core')

function appStyle(dark) {
  const vars = dark
    ? '--foreground:#f3f5f8;--muted-foreground:#9aa4b2;--card:#1b1c20;--secondary:#24262d;--border:rgba(255,255,255,.09)'
    : '--foreground:#16181d;--muted-foreground:#5a6270;--card:#fff;--secondary:#eef0f4;--border:rgba(22,24,29,.09)'
  return `<style>
    :root{color-scheme:${dark?'dark':'light'};--radius:16px;${vars}}
    html,body{background:${dark?'#111214':'#f6f7f9'}!important;margin:0!important;padding:0!important;
      max-width:100%!important;overflow-x:hidden!important;font-size:16px!important;line-height:1.68!important}
    main{padding:12px 16px 112px!important;max-width:100%!important}
    h1{font-size:22px!important;line-height:1.32!important}
    h2{font-size:17px!important;line-height:1.38!important}
    p,li,summary,.lede,.callout,.quiz-ans{font-size:15px!important}
    .fig{background:transparent!important;border:none!important;padding:6px 0!important;margin:12px 0!important}
    svg{max-width:100%!important;height:auto!important}
    *{animation:none!important;transition:none!important}
  </style>`
}

function measure({final}) {
  const errors = new Set()
  const report = (reason, text) => {
    if (errors.size < 12) errors.add(reason + ' ' + text.trim().replace(/\s+/g,' ').slice(0,32))
  }
  function brightness(css) {
    const c = css.match(/^rgb\((\d+), (\d+), (\d+)\)$/)
    if (!c) return null
    const [r,g,b] = c.slice(1).map(v => v/255).map(v => v <= .04045 ? v/12.92 : ((v+.055)/1.055)**2.4)
    return .2126*r + .7152*g + .0722*b
  }
  function contrast(el, text) {
    const style = getComputedStyle(el)
    const fg = brightness(style.color)
    if (fg === null) return
    for (let parent = el; parent; parent = parent.parentElement) {
      const s = getComputedStyle(parent)
      if (s.backgroundImage !== 'none') return
      if (s.backgroundColor === 'rgba(0, 0, 0, 0)') continue
      const bg = brightness(s.backgroundColor)
      if (bg !== null && (Math.max(fg,bg)+.05)/(Math.min(fg,bg)+.05) < 3)
        report('文字对比度低于3:1', text)
      return
    }
  }
  const outside = (a,b) => a.left < b.left-2 || a.right > b.right+2 || a.top < b.top-2 || a.bottom > b.bottom+2
  function scan(root) {
    const boxes = []
    for (const el of [root,...root.querySelectorAll('*')]) {
      if (!el.getClientRects().length || getComputedStyle(el).visibility === 'hidden') continue
      if (el instanceof HTMLElement && el.clientWidth && el.scrollWidth > el.clientWidth+2)
        report('横向溢出或滚动 '+el.localName,el.textContent)
      if (el instanceof HTMLElement && el.clientHeight && el.scrollHeight > el.clientHeight+2 && ['hidden','clip'].includes(getComputedStyle(el).overflowY))
        report('垂直截断',el.textContent)
      if (el instanceof SVGElement) {
        if (!el.ownerSVGElement || el.closest('defs,marker,clipPath,mask,pattern')) continue
        const r = el.getBoundingClientRect()
        if ((r.width || r.height) && outside(r,el.ownerSVGElement.getBoundingClientRect()))
          report('SVG越界 '+el.localName,el.textContent || el.outerHTML)
        if (el.localName==='text') boxes.push({r,el,text:el.textContent})
        continue
      }
      if (/^[→➜➝➞➡]$/.test(el.textContent.trim()) && el.nextElementSibling && el.previousElementSibling) {
        const arrow=el.getBoundingClientRect()
        const next=el.nextElementSibling.getBoundingClientRect()
        if (next.top >= arrow.bottom && next.left < arrow.left)
          report('横向箭头与下一节点分行',el.nextElementSibling.textContent)
      }
      if (el.closest('details:not([open])') && !el.closest('summary')) continue
      for (const t of el.childNodes) {
        if (t.nodeType !== Node.TEXT_NODE || !t.textContent.trim()) continue
        const range = document.createRange()
        range.selectNodeContents(t)
        for (const r of range.getClientRects()) {
          if (!r.width || !r.height) continue
          if (r.left < -2 || r.right > innerWidth+2) report('文字超出屏宽',t.textContent)
          boxes.push({r,el,text:t.textContent})
        }
        contrast(el,t.textContent)
      }
    }
    boxes.sort((a,b)=>a.r.top-b.r.top)
    for (let i=0; i<boxes.length && errors.size<12; i++) {
      const a=boxes[i]
      for(let j=i+1;j<boxes.length && boxes[j].r.top<a.r.bottom-3;j++){
        const b=boxes[j]
        if(a.el!==b.el && Math.min(a.r.right,b.r.right)-Math.max(a.r.left,b.r.left)>3 &&
          a.r.bottom-b.r.top>Math.min(a.r.height,b.r.height)*.35)
          report('文字重叠',a.text.slice(0,12)+' / '+b.text.slice(0,12))
      }
    }
  }
  if (!document.body.innerText.trim()) report('空白卡片','')
  scan(document.body)
  if (final) {
    const quiz=document.querySelector('#sumi-quiz')
    const rows=[...document.querySelectorAll('details')]
    if (!quiz || rows.length!==3 || rows.some(d=>d.open || !d.querySelector('summary') || !d.querySelector('p')))
      report('自测题结构异常','')
    else for (const i of [0,1,2,2]) {
      const summary=rows[i].querySelector('summary')
      const closing=rows[i].open
      summary.scrollIntoView({block:'center',behavior:'instant'})
      const r=summary.getBoundingClientRect()
      if (!r.width || !r.height || !summary.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2))) report('自测题无法点按',summary.innerText)
      summary.click()
      for(const [k,row] of rows.entries()){
        const p=row.querySelector('p')
        const expected=k===i && !closing
        if(row.open!==expected || (expected && (!p.getBoundingClientRect().height || getComputedStyle(p).visibility==='hidden')))
          report('答案未互斥展开或收起',summary.innerText)
      }
      if (!closing) scan(quiz)
      if (closing) rows.forEach(row=>row.open=false)
    }
  }
  return [...errors]
}

async function inspect(html, final) {
  const browser=await chromium.launch({executablePath:process.env.CHROME_PATH,timeout:12000,
    args:['--disable-background-networking','--disable-gpu','--disable-extensions']})
  try {
    const issues=new Map()
    for(const colorScheme of ['light','dark']){
      const page=await browser.newPage({javaScriptEnabled:false,serviceWorkers:'block',colorScheme,hasTouch:true})
      await page.route('**/*',route=>route.abort())
      await page.setContent(html.replace(/<\/head>/i,()=>appStyle(colorScheme==='dark')+'</head>'),{timeout:5000})
      await page.evaluate(()=>document.fonts.ready.then(()=>true))
      for(const width of [320,375,390,430]){
        await page.setViewportSize({width,height:820})
        for(const problem of await page.evaluate(measure,{final})){
          if(issues.size<36 && !issues.has(problem)) issues.set(problem,width+'px '+colorScheme+' '+problem)
        }
      }
      await page.close()
    }
    return {checks:8,issues:[...issues.values()]}
  } finally {await browser.close()}
}
module.exports = inspect
