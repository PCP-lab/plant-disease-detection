"""Disease-risk forecast: day-by-day risk of powdery mildew and leaf spot spreading, for the next week.

From the local weather, scaled by the scanned leaf's severity when the app sends it (weather.adjust_for_leaf)."""

from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Query, status

from app import weather
from app.auth import get_current_uid
from app.schemas import RiskForecast

router = APIRouter(tags=["forecast"])

SeverityParam = Literal["none", "mild", "moderate", "severe"]


# Plain `def`: the weather call blocks, so FastAPI runs this in a worker thread.
@router.get("/risk-forecast", response_model=RiskForecast)
def risk_forecast(
    lat: float = Query(..., ge=-90, le=90),
    lon: float = Query(..., ge=-180, le=180),
    # The leaf's severity per disease. Omitted (older app builds): weather-only risk.
    powdery_mildew_severity: SeverityParam | None = None,
    leaf_spot_severity: SeverityParam | None = None,
    _uid: str = Depends(get_current_uid),
):
    forecast = weather.fetch_weather(lat, lon)
    if forecast is None:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Weather forecast unavailable. Try again later.")
    severity = {k: v for k, v in (("powdery_mildew", powdery_mildew_severity), ("leaf_spot", leaf_spot_severity)) if v}
    return weather.adjust_for_leaf(weather.risk_forecast(forecast), severity or None)
