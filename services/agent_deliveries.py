"""Agent deliveries are read from relational packages and purchases."""
from services.agent_auxiliary_sql import delivery_page, summary


def undelivered_count(agent_id):
    return summary(str(agent_id))['deliveries_count']
