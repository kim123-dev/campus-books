"""실시간 번역 요청·응답 스키마."""

from typing import Literal

from pydantic import BaseModel, Field, field_validator

SupportedTargetLang = Literal["ko", "en", "zh-CN"]

# 한 번의 요청으로 번역할 수 있는 문장 수와 총 글자 수 상한(DeepL 무료 쿼터 보호).
MAX_TRANSLATE_ITEMS = 30
MAX_TRANSLATE_ITEM_CHARS = 2000
MAX_TRANSLATE_TOTAL_CHARS = 4000


class TranslateStatusResponse(BaseModel):
    enabled: bool
    languages: list[str]


class TranslateRequest(BaseModel):
    texts: list[str] = Field(min_length=1, max_length=MAX_TRANSLATE_ITEMS)
    target_lang: SupportedTargetLang

    @field_validator("texts")
    @classmethod
    def validate_texts(cls, values: list[str]) -> list[str]:
        cleaned = [v.strip() for v in values]
        if any(len(v) > MAX_TRANSLATE_ITEM_CHARS for v in cleaned):
            raise ValueError(f"한 문장은 최대 {MAX_TRANSLATE_ITEM_CHARS}자까지 번역할 수 있습니다.")
        if sum(len(v) for v in cleaned) > MAX_TRANSLATE_TOTAL_CHARS:
            raise ValueError(f"한 번에 최대 {MAX_TRANSLATE_TOTAL_CHARS}자까지 번역할 수 있습니다.")
        return cleaned


class TranslatedItem(BaseModel):
    text: str
    detected_source_lang: str | None = None
    cached: bool = False


class TranslateResponse(BaseModel):
    target_lang: SupportedTargetLang
    translations: list[TranslatedItem]
