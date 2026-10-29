from pathlib import Path
from playwright.sync_api import sync_playwright
import json,mimetypes
root=Path.cwd();out=root/'tmp'/'agent_brand_preview'
with sync_playwright() as p:
 browser=p.chromium.launch(channel='chrome')
 page=browser.new_page()
 def serve(route):
  path=route.request.url.split('http://agent-preview.test',1)[-1].split('?',1)[0]
  if path.startswith('/static/'):
   asset=root/path.lstrip('/')
   if asset.is_file(): return route.fulfill(body=asset.read_bytes(),content_type=mimetypes.guess_type(str(asset))[0] or 'application/octet-stream')
  if path.endswith('.html'):
   asset=out/path.lstrip('/')
   if asset.is_file(): return route.fulfill(body=asset.read_bytes(),content_type='text/html; charset=utf-8')
  route.fulfill(json={'ok':True,'count':0,'pendingCount':0,'items':[],'rows':[]})
 page.route('http://agent-preview.test/**',serve)
 errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
 for width in [1440,390]:
  page.set_viewport_size({'width':width,'height':900})
  for name in ['agent_closed_cards','agent_payroll','activities_page','activations_role_list','agent']:
   page.goto('http://agent-preview.test/'+name+'.html',wait_until='networkidle')
   print(json.dumps({'page':name,'width':width,'title':page.title(),'overflow':page.evaluate('document.documentElement.scrollWidth > innerWidth'),'theme':page.locator('body').evaluate('(el)=>getComputedStyle(el).getPropertyValue("--brand")'),'errors':errors}))
   errors.clear()
   if name=='agent_closed_cards':
    page.screenshot(path=str(out/f'cards-{width}.png'),full_page=True)
    page.locator('#menuToggle').click();page.wait_for_timeout(400)
    assert page.locator('#menuToggle').get_attribute('aria-expanded')=='true'
    assert page.locator('#sidebar').evaluate('(el)=>!el.inert')
    assert page.locator('.brand-wordmark img').evaluate('(el)=>el.complete && el.naturalWidth > 0')
    page.screenshot(path=str(out/f'sidebar-{width}.png'),full_page=True)
    page.locator('#sidebarSearch').fill('payment')
    assert page.locator('#sidebar a.nav-link:visible').count()>0
    page.keyboard.press('Escape');page.wait_for_timeout(350)
    assert page.locator('#menuToggle').get_attribute('aria-expanded')=='false'
    assert page.locator('#sidebar').evaluate('(el)=>el.inert')
 browser.close()

