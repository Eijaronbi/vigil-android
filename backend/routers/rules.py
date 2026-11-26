from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import Group, Rule, User
from backend.schemas import RuleIn
from backend.routers.auth import get_current_user

router = APIRouter(prefix="/api/rules", tags=["rules"])


@router.post("")
def create_rule(
    payload: RuleIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    group = db.query(Group).filter(
        Group.id == payload.group_id, Group.user_id == current_user.id
    ).first()
    if not group:
        raise HTTPException(status_code=404, detail="Group not found")
    rule = Rule(
        group_id=payload.group_id,
        rule_type=payload.rule_type,
        value=payload.value,
        priority=payload.priority,
    )
    db.add(rule)
    db.commit()
    db.refresh(rule)
    return rule


@router.get("")
def list_rules(
    group_id: int | None = Query(None),
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    q = db.query(Rule).join(Group).filter(Group.user_id == current_user.id)
    if group_id is not None:
        q = q.filter(Rule.group_id == group_id)
    return q.all()


@router.delete("/{rule_id}", status_code=204)
def delete_rule(
    rule_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    rule = db.query(Rule).join(Group).filter(
        Rule.id == rule_id, Group.user_id == current_user.id
    ).first()
    if not rule:
        raise HTTPException(status_code=404, detail="Rule not found")
    db.delete(rule)
    db.commit()
