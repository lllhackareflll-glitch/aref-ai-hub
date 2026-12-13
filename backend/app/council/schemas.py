"""Pydantic schemas for the council API (no secrets in responses)."""
from pydantic import BaseModel, Field


class CouncilSettings(BaseModel):
    maxRounds: int = Field(default=5, ge=1, le=5)
    tokenBudget: int = Field(default=60000, ge=1000)
    enableOllama: bool = False  # paid; also needs COUNCIL_ENABLE_OLLAMA=true


class CouncilAgentSpec(BaseModel):
    """One council member as sent by the app in POST /council/sessions.

    ``systemPrompt`` is the prompt the user sees and can edit in the
    app; the backend uses it instead of its built-in ROLE_PROMPT for
    that agent (truncated to 4000 chars), while the shared rules
    (Persian, concise, no fake consensus) are always appended.
    ``role`` uses the app's names (``chief`` = backend ``chair``)."""

    id: str = Field(..., min_length=1, max_length=200)
    name: str = Field(default="", max_length=200)
    role: str = Field(default="specialist", max_length=50)
    systemPrompt: str = Field(default="", max_length=4000)


class CouncilSessionCreate(BaseModel):
    title: str = Field(default="", max_length=500)
    message: str = Field(..., min_length=1)
    agentIds: list[str] | None = None
    agents: list[CouncilAgentSpec] | None = None
    settings: CouncilSettings | None = None


class CouncilMessageCreate(BaseModel):
    content: str = Field(..., min_length=1)
    # Optional attached image for council analysis (1.1.70):
    # a data:image/...;base64 URI, capped (~5 MiB image).
    imageDataUrl: str | None = Field(default=None, max_length=7_500_000)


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


class CouncilCodeRegister(BaseModel):
    """Body of POST /council/codes/register (bot only). ``plan`` and
    ``expiresAt`` are optional cross-checks: when given they must
    agree with what the code itself encodes, otherwise 400."""

    code: str = Field(..., min_length=1, max_length=20)
    deviceId: str = Field(..., min_length=1, max_length=200)
    plan: str | int | None = None
    expiresAt: str | None = None


class CouncilCodeConsume(BaseModel):
    """Body of POST /council/codes/consume (app, after local
    activation). The code itself is the credential: only a device
    that holds it — and passed the local checksum — can consume it."""

    deviceId: str = Field(..., min_length=1, max_length=200)
    code: str = Field(..., min_length=1, max_length=20)


class CouncilPendingCodeOut(BaseModel):
    code: str
    deviceId: str
    plan: str
    expiresAt: str
    status: str = "pending"
    createdAt: str = ""
