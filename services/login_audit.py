from __future__ import annotations

from datetime import datetime, timedelta
from typing import Any, Dict, List




def ensure_login_log_indexes() -> None:
    return None


def ensure_user_indexes() -> None:
    return None


def get_login_logs_for_user(user_id: str, limit: int = 20) -> List[Dict[str, Any]]:
    from db import get_supabase_admin
    rows = get_supabase_admin().table('login_logs').select('*').eq('user_id',str(user_id)).order('timestamp',desc=True).limit(min(max(1,limit),300)).execute().data
    result = []
    for row in rows:
        result.append({**row['details'], **{key: row[key] for key in ('user_id','username','role')},
                       '_id': row['id'], 'timestamp': datetime.fromisoformat(row['timestamp'].replace('Z','+00:00')).replace(tzinfo=None)})
    return result


def get_login_stats_for_user(user_id: str, days: int = 30) -> Dict[str, Any]:
    from db import get_supabase_admin
    data = get_supabase_admin().rpc('login_statistics',{'p_user':str(user_id),'p_days':days}).execute().data
    if data.get('last_login'):
        data['last_login'] = datetime.fromisoformat(data['last_login'].replace('Z','+00:00')).replace(tzinfo=None)
    return data


def annotate_login_logs(logs: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    recent_locations = []
    for idx, log in enumerate(logs):
        geo = log.get("geo") or {}
        ip_loc = log.get("ip_location") or {}
        loc_key = (
            (ip_loc.get("country") or "").strip(),
            (ip_loc.get("region") or "").strip(),
            (ip_loc.get("city") or "").strip(),
        )
        if idx < 5 and any(loc_key):
            recent_locations.append(loc_key)

        log["is_new_location"] = False
        if idx >= 5 and any(loc_key) and loc_key not in recent_locations:
            log["is_new_location"] = True

        accuracy = geo.get("accuracy_m")
        try:
            log["is_low_accuracy"] = float(accuracy) > 5000
        except Exception:
            log["is_low_accuracy"] = False

    return logs
