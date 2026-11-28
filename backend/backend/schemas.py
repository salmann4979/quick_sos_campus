from datetime import datetime
from typing import Optional

from pydantic import BaseModel, EmailStr, Field, ConfigDict


class StudentRegister(BaseModel):
    name: str = Field(min_length=2, max_length=100)
    register_number: str = Field(min_length=1, max_length=50)
    department: str = Field(min_length=1, max_length=100)
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)


class StudentLogin(BaseModel):
    register_number: str = Field(min_length=1, max_length=50)
    password: str = Field(min_length=1, max_length=128)


class AdminLogin(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=128)


class StudentResponse(BaseModel):
    id: int
    name: str
    register_number: str
    department: str
    email: EmailStr

    model_config = ConfigDict(from_attributes=True)


class SOSAlertCreate(BaseModel):
    message: Optional[str] = Field(default=None, max_length=500)
    latitude: Optional[float] = Field(default=None, ge=-90, le=90)
    longitude: Optional[float] = Field(default=None, ge=-180, le=180)
    location_accuracy: Optional[float] = Field(default=None, ge=0)


class SOSAlertResponse(BaseModel):
    id: int
    student_id: int
    message: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    location_accuracy: Optional[float] = None
    status: str
    created_at: datetime
    acknowledged_at: Optional[datetime] = None
    resolved_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)


class SOSAlertStatusUpdate(BaseModel):
    status: str = Field(pattern="^(acknowledged|resolved)$")