// Input is private and never echoed. Retain only the script's effect on the reference frame.
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
const require=createRequire(process.env.PLAYWRIGHT_ROOT || new URL('../../resolver/package.json',import.meta.url));
const { chromium }=require('playwright-core');
const mime={'.html':'text/html','.htm':'text/html','.xht':'application/xhtml+xml','.xhtml':'application/xhtml+xml','.css':'text/css','.js':'application/javascript','.svg':'image/svg+xml','.png':'image/png','.ttf':'font/ttf','.woff2':'font/woff2','.woff':'font/woff'};
const origin='http://wpt.test';
const {root,relative}=JSON.parse(fs.readFileSync(0,'utf8'));
let browser;
try {
  browser=await chromium.launch({executablePath:process.env.H2F_CHROME || path.join(process.env.HOME,'Library/Caches/ms-playwright/chromium_headless_shell-1248/chrome-headless-shell-mac-arm64/chrome-headless-shell'),headless:true});
  async function capture(scripts) {
    const context=await browser.newContext({viewport:{width:800,height:600},deviceScaleFactor:1,javaScriptEnabled:scripts,serviceWorkers:'block',colorScheme:'light'});
    try {
      await context.route('**/*',async route=>{
        const url=new URL(route.request().url());
        if(url.origin!==origin) return route.abort();
        const local=path.resolve(root,'.'+decodeURIComponent(url.pathname));
        if(!local.startsWith(root+'/') || !fs.existsSync(local) || !fs.statSync(local).isFile()) return route.fulfill({status:404,body:''});
        return route.fulfill({body:fs.readFileSync(local),contentType:mime[path.extname(local)] || 'application/octet-stream'});
      });
      const page=await context.newPage();
      await page.goto(origin+'/'+relative,{waitUntil:'networkidle',timeout:20000});
      // Do not wait on the page's requestAnimationFrame in the scripts-off context.
      await page.waitForTimeout(200);
      const cdp=await context.newCDPSession(page);
      const snapshot=await cdp.send('DOMSnapshot.captureSnapshot',{computedStyles:[],includeDOMRects:true});
      const doc=snapshot.documents[0];
      const boxes=doc.layout.nodeIndex.map((n,i)=>[snapshot.strings[doc.nodes.nodeName[n]],doc.layout.bounds[i]]);
      const image=await page.screenshot({timeout:10000});
      return {boxes:JSON.stringify(boxes),image};
    } finally {await context.close();}
  }
  const on=await capture(true), off=await capture(false);
  console.log(on.boxes===off.boxes && on.image.equals(off.image)?'static':'script-dependent');
} catch {
  console.error('Blind comparison failed before a classification was available.');
  process.exitCode=1;
} finally {if(browser) await browser.close();}
