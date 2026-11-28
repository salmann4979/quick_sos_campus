
import os
from datetime import datetime, timedelta, timezone
from typing import Optional

import jwt
from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, EmailStr, Field
from pwdlib import PasswordHash
from sqlalchemy import (
    DateTime, Float, ForeignKey, Integer, String, Text,
    create_engine, select
)
from sqlalchemy.orm import DeclarativeBase, Mapped, Session, mapped_column, sessionmaker

load_dotenv()

DATABASE_URL = os.getenv("DATABASE_URL", "").strip()
JWT_SECRET = os.getenv("JWT_SECRET", "").strip()
JWT_EXPIRE_MINUTES = int(os.getenv("JWT_EXPIRE_MINUTES", "1440"))

if not DATABASE_URL:
    raise RuntimeError("DATABASE_URL missing. Configure backend/.env")

if not JWT_SECRET or len(JWT_SECRET) < 32:
    raise RuntimeError("Set a JWT_SECRET of at least 32 characters in backend/.env")

engine = create_engine(DATABASE_URL, pool_pre_ping=True)
SessionLocal = sessionmaker(bind=engine, autoflush=False, autocommit=False)
password_hash = PasswordHash.recommended()
bearer = HTTPBearer(auto_error=False)

app = FastAPI(title="Quick SOS Campus API", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


class Base(DeclarativeBase):
    pass


class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    register_number: Mapped[Optional[str]] = mapped_column(
        String(60), unique=True, nullable=True, index=True
    )
    department: Mapped[Optional[str]] = mapped_column(String(120))
    email: Mapped[str] = mapped_column(
        String(255), unique=True, nullable=False, index=True
    )
    password_hash: Mapped[str] = mapped_column(String(255), nullable=False)
    role: Mapped[str] = mapped_column(String(20), nullable=False, default="student")
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
    )


class Alert(Base):
    __tablename__ = "alerts"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(
        ForeignKey("users.id"), nullable=False, index=True
    )
    emergency_type: Mapped[str] = mapped_column(String(60), nullable=False)
    details: Mapped[Optional[str]] = mapped_column(Text)
    latitude: Mapped[Optional[float]] = mapped_column(Float)
    longitude: Mapped[Optional[float]] = mapped_column(Float)
    location_label: Mapped[str] = mapped_column(
        String(255),
        nullable=False,
        default="UKFCET, Parippally (campus fallback)",
    )
    status: Mapped[str] = mapped_column(
        String(20), nullable=False, default="active", index=True
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
    )


class Contact(Base):
    __tablename__ = "trusted_contacts"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(
        ForeignKey("users.id"), nullable=False, index=True
    )
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    phone: Mapped[str] = mapped_column(String(40), nullable=False)
    relationship: Mapped[Optional[str]] = mapped_column(String(80))


# Request schemas

class StudentRegister(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    register_number: str = Field(min_length=2, max_length=60)
    department: str = Field(min_length=2, max_length=120)
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)


class StudentLogin(BaseModel):
    register_number: str
    password: str


class AdminLogin(BaseModel):
    email: EmailStr
    password: str


class AlertCreate(BaseModel):
    emergency_type: str = Field(min_length=2, max_length=60)
    details: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    location_label: str = Field(
        default="UKFCET, Parippally (campus fallback)",
        max_length=255,
    )


class AlertStatusUpdate(BaseModel):
    status: str


class ContactCreate(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    phone: str = Field(min_length=5, max_length=40)
    relationship: Optional[str] = None


# Database and authentication helpers

def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def user_dict(user: User):
    return {
        "id": user.id,
        "name": user.name,
        "register_number": user.register_number,
        "department": user.department,
        "email": user.email,
        "role": user.role,
    }


def make_token(user: User):
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user.id),
        "role": user.role,
        "iat": now,
        "exp": now + timedelta(minutes=JWT_EXPIRE_MINUTES),
    }
    return jwt.encode(payload, JWT_SECRET, algorithm="HS256")


def get_current_user(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(bearer),
    db: Session = Depends(get_db),
):
    if credentials is None:
        raise HTTPException(status_code=401, detail="Authentication required")

    try:
        payload = jwt.decode(
            credentials.credentials,
            JWT_SECRET,
            algorithms=["HS256"],
        )
        user_id = int(payload["sub"])
    except Exception:
        raise HTTPException(status_code=401, detail="Invalid or expired token")

    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status_code=401, detail="Account not found")

    return user


def require_admin(user: User = Depends(get_current_user)):
    if user.role != "admin":
        raise HTTPException(status_code=403, detail="Admin access required")
    return user


def alert_dict(alert: Alert, db: Session):
    student = db.get(User, alert.user_id)

    return {
        "id": alert.id,
        "user_id": alert.user_id,
        "student_name": student.name if student else "Unknown",
        "register_number": student.register_number if student else None,
        "department": student.department if student else None,
        "emergency_type": alert.emergency_type,
        "details": alert.details,
        "latitude": alert.latitude,
        "longitude": alert.longitude,
        "location_label": alert.location_label,
        "status": alert.status,
        "created_at": (
            alert.created_at.isoformat() if alert.created_at else None
        ),
    }


def create_admin_if_configured():
    email = os.getenv("ADMIN_EMAIL", "").strip().lower()
    password = os.getenv("ADMIN_PASSWORD", "")
    name = os.getenv("ADMIN_NAME", "Quick SOS Admin")

    if not email or not password:
        print("Admin not configured: set ADMIN_EMAIL and ADMIN_PASSWORD in .env")
        return

    with SessionLocal() as db:
        admin = db.scalar(select(User).where(User.email == email))

        if admin:
            if admin.role != "admin":
                admin.role = "admin"
                db.commit()
            return

        admin = User(
            name=name,
            email=email,
            password_hash=password_hash.hash(password),
            role="admin",
        )
        db.add(admin)
        db.commit()


@app.on_event("startup")
def startup():
    Base.metadata.create_all(bind=engine)
    create_admin_if_configured()


# Basic health checks

@app.get("/")
def root():
    return {
        "app": "Quick SOS Campus API",
        "status": "running",
        "docs": "/docs",
    }


@app.get("/health")
def health(db: Session = Depends(get_db)):
    try:
        db.execute(select(1))
        return {"status": "ok", "database": "connected"}
    except Exception:
        raise HTTPException(
            status_code=503,
            detail="Database connection failed. Check DATABASE_URL.",
        )


# Student registration and login

@app.post("/auth/student/register", status_code=201)
def register_student(data: StudentRegister, db: Session = Depends(get_db)):
    register_number = data.register_number.strip().upper()
    email = str(data.email).lower()

    if db.scalar(
        select(User).where(User.register_number == register_number)
    ):
        raise HTTPException(status_code=409, detail="Register number already exists")

    if db.scalar(select(User).where(User.email == email)):
        raise HTTPException(status_code=409, detail="Email already registered")

    user = User(
        name=data.name.strip(),
        register_number=register_number,
        department=data.department.strip(),
        email=email,
        password_hash=password_hash.hash(data.password),
        role="student",
    )

    db.add(user)
    db.commit()
    db.refresh(user)

    return {
        "access_token": make_token(user),
        "token_type": "bearer",
        "user": user_dict(user),
    }


@app.post("/auth/student/login")
def student_login(data: StudentLogin, db: Session = Depends(get_db)):
    register_number = data.register_number.strip().upper()

    user = db.scalar(
        select(User).where(
            User.register_number == register_number,
            User.role == "student",
        )
    )

    if user is None or not password_hash.verify(
        data.password, user.password_hash
    ):
        raise HTTPException(
            status_code=401,
            detail="Invalid register number or password",
        )

    return {
        "access_token": make_token(user),
        "token_type": "bearer",
        "user": user_dict(user),
    }


@app.post("/auth/admin/login")
def admin_login(data: AdminLogin, db: Session = Depends(get_db)):
    email = str(data.email).lower()

    user = db.scalar(
        select(User).where(User.email == email, User.role == "admin")
    )

    if user is None or not password_hash.verify(
        data.password, user.password_hash
    ):
        raise HTTPException(
            status_code=401,
            detail="Invalid admin email or password",
        )

    return {
        "access_token": make_token(user),
        "token_type": "bearer",
        "user": user_dict(user),
    }


@app.get("/me")
def me(user: User = Depends(get_current_user)):
    return user_dict(user)


# Student SOS alerts

@app.post("/alerts", status_code=201)
def create_alert(
    data: AlertCreate,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    alert = Alert(
        user_id=user.id,
        emergency_type=data.emergency_type.strip(),
        details=data.details,
        latitude=data.latitude,
        longitude=data.longitude,
        location_label=data.location_label.strip(),
        status="active",
    )

    db.add(alert)
    db.commit()
    db.refresh(alert)

    return alert_dict(alert, db)


@app.get("/alerts/mine")
def my_alerts(
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    alerts = db.scalars(
        select(Alert)
        .where(Alert.user_id == user.id)
        .order_by(Alert.created_at.desc())
    ).all()

    return [alert_dict(alert, db) for alert in alerts]


# Admin dashboard and alert management

@app.get("/admin/alerts")
def admin_alerts(
    db: Session = Depends(get_db),
    admin: User = Depends(require_admin),
):
    alerts = db.scalars(
        select(Alert).order_by(Alert.created_at.desc())
    ).all()

    return [alert_dict(alert, db) for alert in alerts]


@app.get("/admin/stats")
def admin_stats(
    db: Session = Depends(get_db),
    admin: User = Depends(require_admin),
):
    students = db.scalars(
        select(User).where(User.role == "student")
    ).all()

    alerts = db.scalars(select(Alert)).all()

    return {
        "total_students": len(students),
        "total_alerts": len(alerts),
        "active_alerts": sum(a.status == "active" for a in alerts),
        "resolved_alerts": sum(a.status == "resolved" for a in alerts),
    }


@app.patch("/admin/alerts/{alert_id}/status")
def update_alert_status(
    alert_id: int,
    data: AlertStatusUpdate,
    db: Session = Depends(get_db),
    admin: User = Depends(require_admin),
):
    new_status = data.status.strip().lower()

    if new_status not in {"active", "resolved"}:
        raise HTTPException(
            status_code=422,
            detail="Status must be active or resolved",
        )

    alert = db.get(Alert, alert_id)

    if alert is None:
        raise HTTPException(status_code=404, detail="Alert not found")

    alert.status = new_status
    db.commit()
    db.refresh(alert)

    return alert_dict(alert, db)


# Trusted contacts

@app.get("/contacts")
def list_contacts(
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    contacts = db.scalars(
        select(Contact)
        .where(Contact.user_id == user.id)
        .order_by(Contact.id.desc())
    ).all()

    return [
        {
            "id": c.id,
            "name": c.name,
            "phone": c.phone,
            "relationship": c.relationship,
        }
        for c in contacts
    ]


@app.post("/contacts", status_code=201)
def add_contact(
    data: ContactCreate,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    contact = Contact(
        user_id=user.id,
        name=data.name.strip(),
        phone=data.phone.strip(),
        relationship=data.relationship,
    )

    db.add(contact)
    db.commit()
    db.refresh(contact)

    return {
        "id": contact.id,
        "name": contact.name,
        "phone": contact.phone,
        "relationship": contact.relationship,
    }


@app.delete("/contacts/{contact_id}")
def delete_contact(
    contact_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    contact = db.get(Contact, contact_id)

    if contact is None or contact.user_id != user.id:
        raise HTTPException(status_code=404, detail="Contact not found")

    db.delete(contact)
    db.commit()

    return {"message": "Contact deleted"}
