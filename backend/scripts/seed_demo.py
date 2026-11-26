"""Seed the app-facing schema with a realistic demo tenant.

Usage:
    python -m backend.scripts.seed_demo
    python -m backend.scripts.seed_demo --email me@example.com --password 'secret'

Idempotent: re-running updates the demo rows instead of duplicating them.
Prints the credentials it used so an end-to-end test can log straight in.
"""

from __future__ import annotations

import argparse
import sys
from datetime import datetime, timedelta

from sqlalchemy import select

from backend.database import SessionLocal
from backend.models import (
    DailyReport,
    ExpectedMessage,
    Group,
    Message,
    MonitorTarget,
    Rule,
    SavedUrl,
    User,
    Webhook,
)


def _upsert_user(db, email: str, name: str, password: str) -> User:
    user = db.execute(select(User).where(User.email == email)).scalar_one_or_none()
    if user is None:
        import bcrypt

        user = User(
            name=name,
            email=email,
            password_hash=bcrypt.hashpw(password.encode(), bcrypt.gensalt()).decode(),
            auth_method="password",
            email_verified=True,
        )
        db.add(user)
        db.flush()
    return user


def _upsert_group(db, user: User, name: str, source: str, priority: bool) -> Group:
    group = (
        db.execute(
            select(Group).where(
                Group.user_id == user.id, Group.name == name, Group.source == source
            )
        )
        .scalar_one_or_none()
    )
    if group is None:
        group = Group(
            user_id=user.id,
            source=source,
            name=name,
            external_id=f"{source}:{name.lower().replace(' ', '-')}",
            enabled=True,
            is_priority=priority,
            reply_enabled=True,
        )
        db.add(group)
        db.flush()
    return group


def _seed_messages(db, user: User, groups: list[Group]) -> int:
    now = datetime.utcnow()
    samples = [
        ("Team Standup", "Boss", "Reminder: release checklist must be signed off before 18:00.", 9, "Release checklist pending sign-off."),
        ("Team Standup", "Ada", "Deploy finished on staging. Please validate the alerts pipeline.", 7, "Staging deploy complete."),
        ("Family", "Mum", "Call me when you get a chance, nothing urgent.", 3, None),
        ("Ops", "On-call", "Pager fired: webhook backlog growing on the ingest worker.", 10, "Webhook backlog alert."),
        ("Ops", "Bot", "Nightly digest: 42 messages triaged, 6 escalated.", 5, None),
        ("Team Standup", "Grace", "Can we move the review to Thursday?", 2, None),
    ]
    created = 0
    for index, (group_name, sender, text, score, summary) in enumerate(samples):
        group = next(g for g in groups if g.name == group_name)
        existing = (
            db.execute(
                select(Message).where(
                    Message.group_id == group.id, Message.text == text
                )
            )
            .scalar_one_or_none()
        )
        if existing is not None:
            continue
        db.add(
            Message(
                group_id=group.id,
                source=group.source,
                sender=sender,
                text=text,
                timestamp=now - timedelta(minutes=index * 17),
                importance_score=score,
                summary=summary,
                is_read=False,
                notified=False,
            )
        )
        created += 1
    db.flush()
    return created


def _seed_rules(db, groups: list[Group]) -> int:
    created = 0
    for group in groups:
        for rule_type, value in (("keyword", "release"), ("sender", "Boss")):
            existing = (
                db.execute(
                    select(Rule).where(
                        Rule.group_id == group.id,
                        Rule.rule_type == rule_type,
                        Rule.value == value,
                    )
                )
                .scalar_one_or_none()
            )
            if existing is None:
                db.add(
                    Rule(
                        group_id=group.id,
                        rule_type=rule_type,
                        value=value,
                        priority=5,
                    )
                )
                created += 1
    db.flush()
    return created


def _seed_targets(db, user: User) -> int:
    rows = [
        ("twitter", "account", "vigil_monitor", "Vigil Monitor", True),
        ("reddit", "subreddit", "androiddev", "r/androiddev", True),
        ("hackernews", "query", "flutter performance", "Flutter performance", False),
    ]
    created = 0
    for source, target_type, target_id, label, enabled in rows:
        existing = (
            db.execute(
                select(MonitorTarget).where(
                    MonitorTarget.user_id == user.id,
                    MonitorTarget.target_id == target_id,
                )
            )
            .scalar_one_or_none()
        )
        if existing is None:
            target = MonitorTarget(
                user_id=user.id,
                source=source,
                target_type=target_type,
                target_id=target_id,
                label=label,
                enabled=enabled,
                last_checked=datetime.utcnow(),
            )
            db.add(target)
            db.flush()
            created += 1
            if source == "twitter":
                db.add(
                    SavedUrl(
                        target_id=target.id,
                        url="https://twitter.com/vigil_monitor",
                        title="Vigil Monitor profile",
                        note="Primary monitored account",
                    )
                )
    db.flush()
    return created


def _seed_expected_messages(db, user: User) -> int:
    rows = [
        ("whatsapp", "+234801000000", "invoice,receipt", "Expect the monthly invoice"),
        ("telegram", "Ops Bot", "deploy,rollback", "Deployment notifications"),
    ]
    created = 0
    for platform, contact, keywords, note in rows:
        existing = (
            db.execute(
                select(ExpectedMessage).where(
                    ExpectedMessage.user_id == user.id,
                    ExpectedMessage.platform == platform,
                    ExpectedMessage.contact == contact,
                )
            )
            .scalar_one_or_none()
        )
        if existing is None:
            db.add(
                ExpectedMessage(
                    user_id=user.id,
                    platform=platform,
                    contact=contact,
                    keywords=keywords,
                    note=note,
                    enabled=True,
                )
            )
            created += 1
    db.flush()
    return created


def _seed_webhook(db, user: User) -> int:
    existing = (
        db.execute(
            select(Webhook).where(
                Webhook.user_id == user.id, Webhook.name == "Demo endpoint"
            )
        )
        .scalar_one_or_none()
    )
    if existing is not None:
        return 0
    db.add(
        Webhook(
            user_id=user.id,
            name="Demo endpoint",
            url="https://example.invalid/vigil-hook",
            secret="demo-secret-not-used-in-production",
            events="alert,message",
            enabled=False,
            retry_count=3,
        )
    )
    db.flush()
    return 1


def _seed_daily_report(db, user: User) -> int:
    today = datetime.utcnow().date()
    existing = (
        db.execute(
            select(DailyReport).where(
                DailyReport.user_id == user.id, DailyReport.date == today
            )
        )
        .scalar_one_or_none()
    )
    if existing is not None:
        return 0
    db.add(
        DailyReport(
            user_id=user.id,
            date=today,
            summary_json=(
                '{"summary":"Seeded demo digest",'
                '"highlights":["release checklist pending sign-off",'
                '"webhook backlog alert"],'
                '"counts":{"messages":6,"alerts":2}}'
            ),
        )
    )
    db.flush()
    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Seed demo data for Vigil")
    parser.add_argument("--email", default="demo@vigilapp.io")
    parser.add_argument("--password", default="VigilDemo!2026")
    parser.add_argument("--name", default="Demo User")
    args = parser.parse_args(argv)

    db = SessionLocal()
    try:
        user = _upsert_user(db, args.email, args.name, args.password)
        groups = [
            _upsert_group(db, user, "Team Standup", "telegram", True),
            _upsert_group(db, user, "Family", "whatsapp", False),
            _upsert_group(db, user, "Ops", "slack", True),
        ]
        messages = _seed_messages(db, user, groups)
        rules = _seed_rules(db, groups)
        targets = _seed_targets(db, user)
        expected = _seed_expected_messages(db, user)
        webhooks = _seed_webhook(db, user)
        reports = _seed_daily_report(db, user)
        db.commit()
        print("seed_complete")
        print(f"email={args.email}")
        print(f"password={args.password}")
        print(f"user_id={user.id}")
        print(f"groups={len(groups)} messages_created={messages} rules_created={rules}")
        print(
            f"targets_created={targets} expected_created={expected} "
            f"webhooks_created={webhooks} reports_created={reports}"
        )
    except Exception as exc:
        db.rollback()
        print(f"seed_failed: {exc}", file=sys.stderr)
        return 1
    finally:
        db.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
