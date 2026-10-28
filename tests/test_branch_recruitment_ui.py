import os
from pathlib import Path
from threading import Thread
import pytest
from flask import session, render_template
from werkzeug.serving import make_server
from test_branch_recruitment import recruit_flow
playwright=pytest.importorskip('playwright.sync_api')

def test_branch_interview_hr_approval_onboarding_and_dashboard_browser(recruit_flow,tmp_path):
    client,db,signin,ids,*_=recruit_flow;app=client.application
    @app.get('/_login/<key>')
    def login(key):
        person=db.users.find_one({'_id':ids[key]});session.clear();session.update(role=person['role'],user_id=str(person['_id']),name=person['name']);return 'ok'
    @app.get('/_dashboard')
    def dashboard():return render_template('recruitment_overview.html')
    server=make_server('127.0.0.1',0,app,threaded=True);Thread(target=server.serve_forever,daemon=True).start();base=f'http://127.0.0.1:{server.server_port}';errors=[]
    try:
        with playwright.sync_playwright() as p:
            channel=os.environ.get('PLAYWRIGHT_CHANNEL') or ('msedge' if Path('C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe').exists() else None)
            browser=p.chromium.launch(headless=True,channel=channel);page=browser.new_page(viewport={'width':1440,'height':1000});page.on('pageerror',lambda error:errors.append(str(error)))
            page.goto(base+'/_login/manager');page.goto(base+'/manager/recruitment/register');form=page.locator('.rc-register-form');form.get_by_label('Candidate full name',exact=True).fill('Candidate One');form.get_by_label('Phone',exact=True).fill('0241234567');form.get_by_label('Position applied for',exact=True).fill('Sales Agent');form.get_by_role('button',name='Save candidate',exact=True).click()
            detail=page.locator('.rc-detail');playwright.expect(detail.get_by_role('heading',name='Candidate One',exact=True)).to_be_visible();interview=detail.locator('[data-action=branch_interview]');interview.get_by_label('Candidate attended this interview',exact=True).check();interview.get_by_label('Interview notes',exact=True).fill('Branch manager assessed communication and availability');interview.get_by_role('button',name='Record branch interview',exact=True).click();playwright.expect(detail.locator('[data-action=submit_hr]')).to_be_visible();submit=detail.locator('[data-action=submit_hr]');submit.get_by_label('Responsible HR staff',exact=True).select_option(str(ids['hr']));submit.get_by_role('button',name='Submit suitable candidate to HR',exact=True).click();playwright.expect(detail).to_contain_text('Awaiting HR interview');assert detail.locator('[data-action=approve]').count()==0;page.screenshot(path=str(tmp_path/'manager-candidate-submitted.png'),full_page=True)
            page.goto(base+'/_login/hr');page.goto(base+'/_dashboard');playwright.expect(page.locator('.rc-counter[data-stage=awaiting_hr_interview] strong')).to_have_text('1');page.locator('.rc-counter[data-stage=awaiting_hr_interview]').click();playwright.expect(page.locator('.rc-candidates')).to_contain_text('Candidate One');playwright.expect(page.locator('.rc-notification-count').first).to_have_text('1');page.locator('.rc-notification').first.click();detail=page.locator('.rc-detail');hr_interview=detail.locator('[data-action=hr_interview]');hr_interview.get_by_label('Candidate attended this interview',exact=True).check();hr_interview.get_by_label('Interview notes',exact=True).fill('Attended second interview at HR and recommended');hr_interview.get_by_role('button',name='Record HR interview',exact=True).click();playwright.expect(detail.locator('[data-action=approve]')).to_be_visible();approve=detail.locator('[data-action=approve]');approve.get_by_label('Decision notes',exact=True).fill('HR final recruitment approval');approve.get_by_role('button',name='Approve recruitment as HR',exact=True).click();playwright.expect(detail.locator('[data-action=onboard]')).to_be_visible()
            onboard=detail.locator('[data-action=onboard]');onboard.get_by_label('Assigned branch',exact=True).select_option('Accra');onboard.get_by_label('Assigned manager',exact=True).select_option(str(ids['manager']));onboard.get_by_label('Username',exact=True).fill('new_agent');onboard.get_by_label('Initial password',exact=True).fill('InitialStrong123');onboard.get_by_label('Complete onboarding and activate this employee now',exact=True).check();onboard.get_by_role('button',name='Assign branch and onboard employee',exact=True).click();playwright.expect(detail).to_contain_text('Employee activated:');page.locator('.rc-counter[data-stage=onboarded]').click();playwright.expect(page.locator('.rc-candidates')).to_contain_text('Candidate One');page.locator('.rc-branch[data-staff-branch=Accra]').click();playwright.expect(page.locator('.rc-branch-staff')).to_contain_text('Candidate One');playwright.expect(page.locator('.rc-branch[data-staff-branch=Accra] strong')).to_have_text('3');page.screenshot(path=str(tmp_path/'hr-recruitment-onboarded.png'),full_page=True)
            for key in ['admin','executive']:
                page.goto(base+'/_login/'+key);page.goto(base+'/'+key+'/recruitment?stage=onboarded');playwright.expect(page.locator('.rc-candidates')).to_contain_text('Candidate One');page.locator('.rc-view').click();playwright.expect(page.locator('.rc-detail')).to_contain_text('Final HR decision');assert page.locator('.rc-action-form').count()==0
            page.goto(base+'/_login/manager');page.goto(base+'/manager/recruitment');playwright.expect(page.locator('.rc-counter[data-stage=onboarded] strong')).to_have_text('1');page.set_viewport_size({'width':390,'height':844});page.reload();playwright.expect(page.locator('.rc-counter[data-stage=onboarded] strong')).to_have_text('1');assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth');page.screenshot(path=str(tmp_path/'branch-recruitment-mobile.png'),full_page=True)
            assert not errors,errors;browser.close()
    finally:server.shutdown()
