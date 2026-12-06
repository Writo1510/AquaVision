"""One shared HTTP client for GBIF / WoRMS / Wikipedia calls."""
import httpx

from ..config import settings

client = httpx.Client(
    timeout=settings.http_timeout,
    headers={"User-Agent": settings.user_agent},
    follow_redirects=True,
)