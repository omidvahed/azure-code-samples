ARG PYTHON_BASE
FROM ${PYTHON_BASE}
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /opt/service
COPY constraints.txt /opt/constraints.txt
COPY network-demo-backend/requirements.txt ./requirements.txt
RUN python -m pip install --no-cache-dir -r requirements.txt
COPY network-demo-backend/app.py ./app.py
USER 10001:10001
EXPOSE 3001
CMD ["python", "-m", "uvicorn", "app:app", "--host", "0.0.0.0", "--port", "3001", "--no-access-log", "--log-level", "warning"]