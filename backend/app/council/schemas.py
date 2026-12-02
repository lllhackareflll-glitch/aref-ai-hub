"""Pydantic schemas for the council API (no secrets in responses)."""
from pydantic import BaseModel, Field


class CouncilSettings(BaseModel):
    maxRounds: int = Field(default=5, ge=1, le=5)
    tokenBudget: int = Field(default=60000, ge=1000)
    enableOllama: bool = False  # paid; also needs COUNCIL_ENABLE_OLLAMA=true


class CouncilSessionCreate(BaseModel):
    title: str = Field(default="", max_length=500)
    message: str = Field(..., min_length=1)
    agentIds: list[str] | None = None
    settings: CouncilSettings | None = None


class CouncilMessageCreate(BaseModel):
    content: str = Field(..., min_length=1)


class CouncilMessageOut(BaseModel):
    id: str
    agentId: str | None = None
    agentName: str = ""
    role: str = ""
    content: str = ""
    round: int = 0
    type: str = "agent"
    createdAt: str = ""
    tokensUsed: int = 0


class CouncilVoteOut(BaseModel):
    agentId: str
    agentName: str
    choice: str
    reason: str = ""


class CouncilSummaryOut(BaseModel):
    requestSummary: str = ""
    research: str = ""
    bestSolution: str = ""
    reasons: str = ""
    dissent: str = ""
    risks: str = ""
    confidence: str = ""
    nextSteps: str = ""


class CouncilSessionOut(BaseModel):
    sessionId: str
    title: str = ""
    status: str = "running"
    currentRound: int = 0
    messages: list[CouncilMessageOut] = []
    votes: list[CouncilVoteOut] = []
    summary: CouncilSummaryOut | None = None
    tokenUsage: dict = {"total": 0, "budget": 60000}
    isArchived: bool = False


class CouncilSessionListItem(BaseModel):
    sessionId: str
    title: str = ""
    status: str = "running"
    currentRound: int = 0
    isArchived: bool = False
    createdAt: str = ""


class CouncilProviderHealth(BaseModel):
    name: str
    configured: bool
    status: str  # ok | no_key | invalid_key | rate_limited
    dailyUsed: int
    dailyLimit: int


class CouncilHealthOut(BaseModel):
    status: str  # ok | degraded
    providers: list[CouncilProviderHealth]
    version: str
