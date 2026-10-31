from flask import Blueprint, render_template, request, session, redirect, url_for
from datetime import datetime
login_logs_bp = Blueprint('login_logs', __name__)

# MongoDB connection



def _parse_user_agent(user_agent_str: str) -> dict:
    ua = user_agent_str or ""
    try:
        from user_agents import parse as ua_parse

        parsed = ua_parse(ua)
        return {
            "browser": parsed.browser.family or "Unknown",
            "platform": parsed.os.family or "Unknown",
        }
    except Exception:
        ua_lc = ua.lower()
        browser = "Unknown"
        if "chrome" in ua_lc and "safari" in ua_lc and "edge" not in ua_lc:
            browser = "Chrome"
        elif "safari" in ua_lc and "chrome" not in ua_lc:
            browser = "Safari"
        elif "firefox" in ua_lc:
            browser = "Firefox"
        elif "edge" in ua_lc:
            browser = "Edge"
        elif "msie" in ua_lc or "trident" in ua_lc:
            browser = "IE"

        platform = "Unknown"
        if "windows" in ua_lc:
            platform = "Windows"
        elif "mac os" in ua_lc or "macintosh" in ua_lc:
            platform = "macOS"
        elif "android" in ua_lc:
            platform = "Android"
        elif "iphone" in ua_lc or "ipad" in ua_lc:
            platform = "iOS"
        elif "linux" in ua_lc:
            platform = "Linux"

        return {"browser": browser, "platform": platform}

@login_logs_bp.route('/login_logs', methods=['GET'])
def login_logs():
    from flask import abort
    from login import get_current_identity
    from db import get_supabase_admin
    from datetime import timedelta
    identity = get_current_identity()
    if not identity.get('is_authenticated'):
        return redirect(url_for('login.login'))
    uid = identity['user_id']
    selected_date = request.args.get('date')
    query = get_supabase_admin().table('login_logs').select('*').eq('user_id', uid)
    if selected_date:
        try:
            start = datetime.strptime(selected_date, '%Y-%m-%d')
        except ValueError:
            abort(400)
        query = query.gte('timestamp', start.isoformat()+'Z').lt('timestamp', (start+timedelta(days=1)).isoformat()+'Z')
    page = request.args.get('page', 1, type=int)
    if page is None or page < 1 or page > 100000:
        abort(400)
    rows = query.order('timestamp', desc=True).order('id').range((page-1)*100,page*100-1).execute().data
    logs = []
    for row in rows:
        details = row['details']
        parsed = _parse_user_agent(details.get('user_agent',''))
        logs.append(dict(timestamp=datetime.fromisoformat(row['timestamp'].replace('Z','+00:00')).strftime('%Y-%m-%d %H:%M:%S'),
            ip=details.get('ip','N/A'), browser=parsed['browser'], platform=parsed['platform'],
            location={k:v for k,v in (details.get('location') or details.get('ip_location') or {}).items() if v}))
    return render_template('login_logs.html', logs=logs,username=identity.get('username',''),selected_date=selected_date)
