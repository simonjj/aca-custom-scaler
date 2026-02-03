FROM python:3.11-slim

WORKDIR /app

# Install gRPC dependencies
RUN pip install --no-cache-dir grpcio grpcio-tools grpcio-reflection

# Copy proto file and generate Python code
COPY externalscaler.proto .
RUN python -m grpc_tools.protoc -I. --python_out=. --grpc_python_out=. externalscaler.proto

# Copy server code
COPY server.py .

# Configuration
ENV PORT=5050
ENV METRIC_VALUE=3
EXPOSE 5050

# Run the gRPC server
CMD ["python", "-u", "server.py"]
