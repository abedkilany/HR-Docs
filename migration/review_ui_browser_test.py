# Optional developer test: Python Playwright + Chromium, synthetic data only. Not required on owner PC.
import json, os, subprocess, tempfile
from pathlib import Path
from playwright.sync_api import sync_playwright
root=Path(__file__).resolve().parent
with tempfile.TemporaryDirectory() as d:
    p=subprocess.Popen(['node','--input-type=module','-e',"import {fixture} from './review_ui_fixture.mjs';import {startReview} from './review_ui.mjs';const {url}=await startReview({...fixture(),output:process.argv[1]});console.log(url);",d],cwd=root,stdout=subprocess.PIPE,text=True)
    try:
        url=p.stdout.readline().strip(); assert url.startswith('http://127.0.0.1:')
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH','/usr/bin/chromium'),args=['--no-sandbox'])
            page=browser.new_page(); errors=[]; outside=[]
            page.on('pageerror',lambda err:errors.append(str(err)))
            page.on('request',lambda req: outside.append(req.url) if not req.url.startswith(url) else None)
            page.goto(url); page.locator('#view h2').first.wait_for(); assert page.locator('html').get_attribute('dir')=='rtl'
            page.locator('#language').click(); assert page.locator('html').get_attribute('dir')=='ltr'
            assert 'Synthetic <img src=x>' in page.locator('#view').inner_text(); assert page.locator('img').count()==0
            page.get_by_label('Proposed decision',exact=True).select_option('propose_link');page.locator('#save').click();page.wait_for_function("document.querySelector('#status').textContent.includes('DECISION_REASON_REQUIRED')")
            assert not list(Path(d).iterdir());page.get_by_label('Candidate',exact=True).select_option(index=1);page.get_by_label('Reason (required unless pending)',exact=True).fill('Synthetic reviewed')
            page.locator('#mappingTab').click();page.get_by_label('Proposed enabled job',exact=True).select_option(index=1);assert page.get_by_label('Proposed enabled job',exact=True).locator('option').count()==2;page.get_by_label('Selection reason',exact=True).fill('Synthetic mapping')
            page.locator('#otherTab').click();assert 'Unresolved exception categories' in page.locator('#view').inner_text()
            page.locator('#save').click();page.wait_for_function("document.querySelector('#status').textContent.includes('BLOCKED_NO_IMPORT')")
            out=list(Path(d).iterdir());assert len(out)==1; summary=json.loads((out[0]/'summary.json').read_text());assert summary['unresolvedExcel']==0 and summary['unmappedGroups']==0 and not summary['ownerApprovalVerified']
            assert not errors,errors;assert not outside,outside;browser.close()
        print('PASS: Chromium UI Arabic/English, literal text safety, invalid decision rejection, candidate comparison, enabled job mapping, exceptions tab and local save; no external requests.')
    finally:
        p.terminate();p.wait(timeout=5)
