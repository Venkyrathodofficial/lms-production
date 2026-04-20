from fastapi import APIRouter

router = APIRouter()

@router.get("/recommendations")
async def get_recommendations():
    return {"recommendations": ["Study Math", "Practice Science"]}