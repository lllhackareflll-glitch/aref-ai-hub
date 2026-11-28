"""Task queue: one task, one account; runs are sequential per account."""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ..database import get_db
from ..models import AgentAccount, Task
from ..schemas import TaskCreate, TaskOut
from ..services.task_queue import enqueue_task

router = APIRouter(prefix="/tasks", tags=["tasks"])


@router.post("/accounts/{account_id}", response_model=TaskOut, status_code=201)
def create_task(account_id: str, payload: TaskCreate, db: Session = Depends(get_db)):
    account = db.query(AgentAccount).filter(AgentAccount.id == account_id).first()
    if account is None:
        raise HTTPException(status_code=404, detail="account not found")
    task = Task(account_id=account.id, title=payload.title, instruction=payload.instruction)
    db.add(task)
    db.commit()
    db.refresh(task)
    enqueue_task(task.id, account.id)  # best-effort; False when Redis is down
    return TaskOut(id=task.id, account_id=account.id, title=task.title, status=task.status)


@router.get("/accounts/{account_id}", response_model=list[TaskOut])
def list_tasks(account_id: str, db: Session = Depends(get_db)):
    tasks = db.query(Task).filter(Task.account_id == account_id).all()
    return [TaskOut(id=t.id, account_id=t.account_id, title=t.title, status=t.status) for t in tasks]
