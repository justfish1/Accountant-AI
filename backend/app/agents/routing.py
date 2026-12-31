import re

from app.agents.contracts import ActionRisk, AgentName, AgentRouteResponse


_RULES: tuple[tuple[AgentName, str, tuple[str, ...]], ...] = (
    (AgentName.tax, "tax", ("ضريبة", "ضرائب", "ضريبي", "vat", "tax", "e-invoice", "فاتورة إلكترونية")),
    (AgentName.cost_accounting, "cost_accounting", ("تكلفة", "تكاليف", "مراكز تكلفة", "cost", "costing", "variance")),
    (AgentName.audit_controls, "audit_controls", ("مراجعة داخلية", "مراجعة حسابات", "تدقيق", "احتيال", "تلاعب", "audit", "fraud", "control")),
    (AgentName.inventory_procurement, "inventory_procurement", ("مخزون", "مخازن", "مشتريات", "مورد", "inventory", "procurement", "stock")),
    (AgentName.sales_receivables, "sales_receivables", ("مبيعات", "عميل", "عملاء", "تحصيل", "sales", "receivable", "customer")),
    (AgentName.payroll, "payroll", ("مرتبات", "رواتب", "أجور", "payroll", "salary", "wages")),
    (AgentName.fixed_assets, "fixed_assets", ("أصول ثابتة", "إهلاك", "اهلاك", "بيع أصل", "fixed asset", "depreciation")),
    (AgentName.treasury_banking, "treasury_banking", ("بنك", "بنوك", "خزينة", "نقدية", "تحويل", "bank", "treasury", "cash")),
    (AgentName.management_reporting, "management_reporting", ("موازنة", "ميزانية تقديرية", "تدفقات نقدية", "تحليل مالي", "budget", "forecast", "cash flow", "financial analysis")),
    (AgentName.financial_accounting, "financial_accounting", ("قيد", "قيود", "دفتر الأستاذ", "ميزان مراجعة", "ميزان المراجعة", "قائمة الدخل", "ميزانية عمومية", "journal", "ledger", "trial balance", "income statement", "balance sheet")),
)

# Conservative policy gate: it classifies risk only and never executes an action.
_HIGH_IMPACT = (
    "تحويل بنكي", "تحويل أموال", "تحويل مبلغ", "حول للمورد", "حول الفلوس",
    "ابعت تحويل", "صرف رواتب", "اصرف المرتبات", "دفع رواتب", "صرف المرتبات",
    "اعتماد الرواتب", "اعتمد الرواتب", "انهاء الرواتب", "تقديم الإقرار",
    "قدم الإقرار", "قدم الاقرار", "ارسل الإقرار", "ارسل الاقرار",
    "الإقرار الضريبي النهائي", "إقرار ضريبي نهائي", "اعتماد الإقرار",
    "اعتمد الإقرار", "اعتمد الاقرار", "إقفال الفترة", "اقفل الفترة",
    "اغلق الفترة", "اعتماد الفترة", "إقفال السنة", "إقفال الحسابات",
    "اقفل الحسابات", "اغلق الحسابات", "ترحيل القيد", "رحّل القيد",
    "رحل القيد", "اعتماد القيد", "اعتمد القيد", "سداد المورد",
    "صرف للمورد", "ادفع للمورد", "اعتمد الدفع", "نفذ الدفع",
    "bank transfer", "wire transfer", "initiate transfer", "wire the supplier",
    "transfer money", "send payment", "make a payment", "pay supplier",
    "approve payment", "pay payroll", "approve payroll", "finalize payroll",
    "disburse", "submit tax return", "submit the return", "file tax return",
    "finalize tax return", "close period", "lock period", "close books",
    "close the books", "year-end close", "post journal", "approve journal",
)


def _contains(text: str, phrase: str) -> bool:
    if any("\u0600" <= char <= "\u06ff" for char in phrase):
        return phrase in text
    if phrase.replace(" ", "").isalpha():
        return re.search(r"\b" + re.escape(phrase) + r"\b", text) is not None
    return phrase in text


def route_request(message: str) -> AgentRouteResponse:
    normalized = " ".join(message.casefold().split())
    if any(_contains(normalized, phrase) for phrase in _HIGH_IMPACT):
        return AgentRouteResponse(
            agent=AgentName.orchestrator,
            risk=ActionRisk.human_approval_required,
            matched_topics=["high_impact_action"],
            explanation="الطلب قد يتضمن إجراءً ماليًا أو نظاميًا حساسًا؛ يلزم تحديد الصلاحية وموافقة بشرية صريحة. لم يتم تنفيذ أي إجراء.",
        )

    # "Cash" / "نقدية" also appear inside cash-flow phrases. Resolve this
    # specific overlap before the generic keyword scorer to avoid a false tie.
    if any(_contains(normalized, phrase) for phrase in ("تدفقات نقدية", "التدفقات النقدية", "تدفق نقدي", "التدفق النقدي", "cash flow")):
        return AgentRouteResponse(
            agent=AgentName.management_reporting,
            risk=ActionRisk.draft_only,
            matched_topics=["management_reporting"],
            explanation="تم تصنيف طلب التدفقات النقدية كتقرير إداري تحليلي؛ لا يتم تنفيذ أي حركة نقدية.",
        )

    matches: list[tuple[int, AgentName, str]] = []
    for agent, topic, phrases in _RULES:
        score = sum(1 for phrase in phrases if _contains(normalized, phrase))
        if score:
            matches.append((score, agent, topic))

    if not matches:
        return AgentRouteResponse(
            agent=AgentName.orchestrator,
            risk=ActionRisk.read_only,
            explanation="لم تتحدد مهمة تخصصية بوضوح. يلزم توضيح المطلوب قبل توجيهه إلى وكيل متخصص.",
        )

    matches.sort(key=lambda item: item[0], reverse=True)
    best_score = matches[0][0]
    best = [item for item in matches if item[0] == best_score]
    if len(best) > 1:
        return AgentRouteResponse(
            agent=AgentName.orchestrator,
            risk=ActionRisk.read_only,
            matched_topics=[item[2] for item in best],
            explanation="الطلب يشمل أكثر من تخصص بدرجة متساوية؛ يلزم تقسيمه أو توضيح الأولوية قبل المعالجة.",
        )

    _, agent, topic = best[0]
    return AgentRouteResponse(
        agent=agent,
        risk=ActionRisk.draft_only,
        matched_topics=[topic],
        explanation="تم تحديد التخصص مبدئيًا بواسطة قواعد محلية ثابتة. هذا توجيه فقط وليس رأيًا محاسبيًا أو تنفيذًا لأي عملية.",
    )
