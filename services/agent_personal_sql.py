"""Native Supabase self-service attendance, leave and daily activity workflows."""
from datetime import date

from flask import abort, g, jsonify, render_template, request

from services import agent_sql, auth_store, work_time
from services.agent_auxiliary_sql import table
from services.agent_reports_sql import identity, day


def policy():
    if not hasattr(g,'_agent_work_policy'):
        rows=table('work_time_settings').select('*').eq('_id','organization').limit(1).execute().data
        result={**work_time.DEFAULT,**(rows[0] if rows else {})}
        for key in ('start_time','end_time'):
            result[key]=result[key][:5]
        g._agent_work_policy=result
    return g._agent_work_policy


def fetch_all(factory):
    rows=[]
    offset=0
    while True:
        batch=factory().range(offset,offset+499).execute().data
        rows.extend(batch)
        if len(batch)<500:
            return rows
        offset+=500


def payload():
    data=request.get_json(silent=True) or request.form.to_dict()
    if not isinstance(data,dict):
        abort(400,description='Enter a valid record.')
    return data


def mutate(operation,data,original):
    key=request.headers.get('Idempotency-Key') or original.get('request_key') or original.get('request_id')
    if not isinstance(key,str) or not 8<=len(key)<=200:
        abort(400,description='A request key is required. Refresh and try again.')
    return agent_sql.rpc('agent_personal_mutation',dict(p_actor=identity()['user_id'],p_operation=operation,p_request_key=key,p_data=data))


def attendance_document(row=None):
    data={**(row or {})}
    data['attendance_date']=data.get('attendance_date') or date.today().isoformat()
    for key in ('report_to_work_at','lunch_start_at','lunch_return_at','leave_office_at'):
        data[key]=data.get(key) or ''
    data['events']=data.get('events') or []
    data['schedule']=data.get('schedule') or {}
    data['id']=data.get('_id','')
    from routes.attendance import _compute_status
    data['status']=_compute_status(data)
    return data


def attendance_page():
    user=auth_store.find_user(identity()['user_id'])
    from routes.attendance import ATTENDANCE_ACTIONS
    return render_template('attendance_page.html',attendance_role='agent',sidebar_template='side_bar.html',
        page_title='Log Time',active_page='attendance',user_name=user['name'],user_branch=user.get('branch') or '',
        user_position=user.get('position') or '',today_date=date.today().isoformat(),attendance_actions=ATTENDANCE_ACTIONS)


def attendance_today():
    rows=table('attendance_workdays').select('*').eq('user_id',identity()['user_id']).eq('attendance_date',date.today().isoformat()).limit(1).execute().data
    return jsonify(ok=True,attendance=attendance_document(rows[0] if rows else None))


def attendance_history():
    limit=request.args.get('limit',10,type=int)
    if limit is None or not 1<=limit<=31:
        abort(400)
    rows=table('attendance_workdays').select('*').eq('user_id',identity()['user_id']).order('attendance_date',desc=True).limit(limit).execute().data
    return jsonify(ok=True,history=[attendance_document(row) for row in rows])


def attendance_action():
    data=payload()
    try:
        geo=work_time.location(data,None)
    except ValueError as error:
        abort(400,description=str(error))
    result=mutate('attendance',dict(action=data.get('action'),location=geo),data)
    result['attendance']=attendance_document(result['attendance'])
    return jsonify(result)


def personal_summary():
    uid=identity()['user_id']
    user=auth_store.find_user(uid)
    start=day(request.args.get('from'),date.today().replace(day=1))
    end=day(request.args.get('to'))
    if end<start or (end-start).days>365 or end>date.today():
        abort(400,description='Report range must be up to 366 days and cannot end in the future.')
    rows=table('attendance_workdays').select('*').eq('user_id',uid).gte('attendance_date',start.isoformat()).lte('attendance_date',end.isoformat()).order('attendance_date').execute().data
    user['leaves']=fetch_all(lambda:table('employee_leaves').select('*').eq('employee_id',uid).order('created_at').order('_id'))
    current=policy()
    return jsonify(ok=True,summary=work_time.summary(None,user,start,end,records=rows,policy_document=current),
        settings={key:current[key] for key in work_time.DEFAULT},leaves=work_time.leave_rows(user))


def leave_request():
    data=payload()
    if data.get('employee_id') and data['employee_id']!=identity()['user_id']:
        abort(403)
    if not data.get('start_date'):
        abort(400,description='A start date is required.')
    start=day(data.get('start_date'))
    if data.get('leave_type','Annual') not in {'Permission','Annual','Sick','Maternity','Paternity','Emergency','Unpaid','Study','Compassionate'}:
        abort(400,description='Invalid leave type.')
    reason=data.get('reason')
    if not isinstance(reason,str) or not 1<=len(reason.strip())<=1000:
        abort(400,description='Provide a reason within 1000 characters.')
    raw_days=data.get('days')
    try:
        if isinstance(raw_days,bool) or str(int(raw_days))!=str(raw_days) or not 1<=int(raw_days)<=366:
            raise ValueError
    except (TypeError,ValueError):
        abort(400,description='Days must be a whole number between 1 and 366.')
    return jsonify(mutate('leave_request',dict(start_date=start.isoformat(),days=int(raw_days),
        leave_type=data.get('leave_type','Annual'),reason=reason.strip()),data))


def settings():
    identity()
    if request.method!='GET':
        abort(403)
    return jsonify(ok=True,settings={key:policy()[key] for key in work_time.DEFAULT})


def activities_page():
    user=auth_store.find_user(identity()['user_id'])
    from routes.activities import ACTIVITY_CATEGORIES, ACTIVITY_PRIORITIES
    return render_template('activities_page.html',page_title='Activities',active_page='activities',activities_role='agent',
        categories=ACTIVITY_CATEGORIES,priorities=ACTIVITY_PRIORITIES,today_date=date.today().isoformat(),
        user_name=user['name'],user_branch=user.get('branch') or '',user_role_label='Agent',sidebar_template='side_bar.html')


def activities_list():
    uid=identity()['user_id']; selected=day(request.args.get('date')).isoformat()
    rows=fetch_all(lambda:table('user_daily_activities').select('*').eq('user_id',uid).eq('activity_date',selected).eq('is_deleted',False).order('sequence'))
    for row in rows:
        row['id']=row['_id']
    from routes.activities import _day_summary
    return jsonify(ok=True,date=selected,records=rows,summary=_day_summary(rows))


def activities_add():
    data=payload()
    from routes.activities import ACTIVITY_CATEGORIES, ACTIVITY_PRIORITIES
    clean={key:data.get(key,'') for key in ('title','details','location','outcome')}
    for key,limit in {'title':200,'details':5000,'location':500,'outcome':2000}.items():
        if not isinstance(clean[key],str) or len(clean[key].strip())>limit or (key=='title' and not clean[key].strip()):
            abort(400,description='Enter valid activity text within the allowed length.')
        clean[key]=clean[key].strip()
    clean.update(activity_date=day(data.get('activity_date')).isoformat(),
        category=data.get('category') if data.get('category') in ACTIVITY_CATEGORIES else 'Other',
        priority=data.get('priority') if data.get('priority') in ACTIVITY_PRIORITIES else 'Normal')
    return jsonify(mutate('activity_add',clean,data))


def activities_delete(activity_id):
    return jsonify(mutate('activity_delete',dict(id=activity_id),payload()))
