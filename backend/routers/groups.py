from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import Group, User
from backend.schemas import GroupIn, GroupOut
from backend.routers.auth import get_current_user

router = APIRouter(prefix="/api/groups", tags=["groups"])


class GroupPatch(BaseModel):
    is_priority: bool | None = None
    enabled: bool | None = None


@router.post("", response_model=GroupOut)
def create_group(
    payload: GroupIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    group = Group(
        user_id=current_user.id,
        source=payload.source,
        name=payload.name,
        external_id=payload.external_id,
    )
    db.add(group)
    db.commit()
    db.refresh(group)
    return group


@router.get("", response_model=list[GroupOut])
def list_groups(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    return db.query(Group).filter(Group.user_id == current_user.id).all()


@router.patch("/{group_id}", response_model=GroupOut)
def patch_group(
    group_id: int,
    payload: GroupPatch,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    group = db.query(Group).filter(
        Group.id == group_id, Group.user_id == current_user.id
    ).first()
    if not group:
        raise HTTPException(status_code=404, detail="Group not found")
    if payload.is_priority is not None:
        group.is_priority = payload.is_priority
    if payload.enabled is not None:
        group.enabled = payload.enabled
    db.commit()
    db.refresh(group)
    return group


@router.delete("/{group_id}", status_code=204)
def delete_group(
    group_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    group = db.query(Group).filter(
        Group.id == group_id, Group.user_id == current_user.id
    ).first()
    if not group:
        raise HTTPException(status_code=404, detail="Group not found")
    db.delete(group)
    db.commit()
