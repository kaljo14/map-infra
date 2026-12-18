"""Expose Kubernetes outcomes and the rental worker's validated summary."""
import json
import ssl
from datetime import datetime, timedelta
from functools import lru_cache
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

SERVICE_ACCOUNT = Path("/var/run/secrets/kubernetes.io/serviceaccount")
TLS = ssl.create_default_context(cafile=str(SERVICE_ACCOUNT / "ca.crt"))
COUNTS = ("total", "unplaced", "new", "changed", "missing", "withdrawn", "relisted")
NAME = "rental-shadow"


def api(path):
    token = (SERVICE_ACCOUNT / "token").read_text().strip()
    request = Request(f"https://kubernetes.default.svc{path}", headers={"Authorization": f"Bearer {token}"})
    with urlopen(request, context=TLS, timeout=2) as response:
        return response.read()


def timestamp(value):
    return datetime.fromisoformat(value).timestamp() if value else 0


@lru_cache(maxsize=32)
def completed_summary(job_name, job_uid):
    query = urlencode({"labelSelector": f"batch.kubernetes.io/controller-uid={job_uid}"})
    pods = json.loads(api(f"/api/v1/namespaces/lonctus/pods?{query}"))["items"]
    pod = next(p for p in pods if p["status"]["phase"] == "Succeeded")
    summaries = [container_summary(pod["metadata"]["name"], c["name"])
                 for c in pod["spec"]["containers"]]
    return {key: sum(row[key] for row in summaries) for key in COUNTS}


def container_summary(pod, container):
    output = api(f"/api/v1/namespaces/lonctus/pods/{pod}/log?container={container}&tailLines=12")
    for line in reversed(output.splitlines()):
        if not line.startswith(b"{"):
            continue
        result = json.loads(line)
        if result.get("status") in ("preview", "complete") and result.get("compared") and all(
            type(result.get(key)) is int and result[key] >= 0 for key in COUNTS
        ):
            return result
    raise ValueError(f"No summary for {pod}/{container}")


def missed_slot(cron):
    spec = cron["spec"]
    if spec.get("suspend"):
        return False
    minute, hours, _, _, weekdays = spec["schedule"].split()
    now = datetime.now(ZoneInfo(spec["timeZone"]))
    slots = [
        (now - timedelta(days=offset)).replace(hour=int(hour), minute=int(minute), second=0, microsecond=0)
        for offset in range(8)
        if weekdays == "*" or (now - timedelta(days=offset)).weekday() < 5
        for hour in hours.split(",")
    ]
    cutoff = now.timestamp() - spec["startingDeadlineSeconds"]
    due = max(slot.timestamp() for slot in slots if slot.timestamp() <= cutoff)
    last = max(timestamp(cron.get("status", {}).get("lastScheduleTime")),
               timestamp(cron["metadata"]["creationTimestamp"]),
               timestamp(cron["metadata"].get("annotations", {}).get("monitoring.lonctus.com/schedule-since")))
    return due > last and not cron.get("status", {}).get("active")


def metrics():
    cron = json.loads(api(f"/apis/batch/v1/namespaces/lonctus/cronjobs/{NAME}"))
    query = urlencode({"labelSelector": f"app={NAME}"})
    jobs = json.loads(api(f"/apis/batch/v1/namespaces/lonctus/jobs?{query}"))["items"]
    terminal = []
    for job in jobs:
        for condition in job.get("status", {}).get("conditions", []):
            if condition["status"] == "True" and condition["type"] in ("Complete", "Failed"):
                terminal.append((timestamp(condition["lastTransitionTime"]), condition["type"], job))
    terminal.sort(key=lambda run: run[0], reverse=True)
    values = {
        "running": int(any(not j.get("status", {}).get("completionTime")
                           and not any(c["type"] == "Failed" and c["status"] == "True"
                                       for c in j.get("status", {}).get("conditions", []))
                           for j in jobs)),
        "schedule_missed": int(missed_slot(cron)),
    }
    if terminal:
        finished, outcome, last_job = terminal[0]
        values["last_finished_timestamp_seconds"] = finished
        values["last_success"] = int(outcome == "Complete")
        values["last_duration_seconds"] = max(0, finished - timestamp(
            last_job["status"].get("startTime") or last_job["metadata"]["creationTimestamp"]))
    successful = next(((finished, job) for finished, outcome, job in terminal if outcome == "Complete"), None)
    if successful:
        finished, job = successful
        values["last_successful_timestamp_seconds"] = finished
        try:
            result = completed_summary(job["metadata"]["name"], job["metadata"]["uid"])
        except (OSError, ValueError, StopIteration) as error:
            print(f"Summary unavailable: {type(error).__name__}", flush=True)
            values["summary_available"] = 0
        else:
            values["summary_available"] = 1
            values.update({f"listings_{key}": result[key] for key in COUNTS})
    return "".join(f'rental_scrape_{key}{{source="all"}} {value}\n' for key, value in values.items())


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/health":
            self.send_response(200)
            self.end_headers()
            return
        if self.path != "/metrics":
            self.send_error(404)
            return
        try:
            payload = metrics().encode()
        except (OSError, ValueError, KeyError) as error:
            print(f"Metrics unavailable: {type(error).__name__}", flush=True)
            self.send_error(503)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
