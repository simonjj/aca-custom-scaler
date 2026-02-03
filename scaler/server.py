"""
KEDA External Scaler gRPC Server

A simple implementation of the KEDA external scaler interface.
Returns a configurable metric value via the METRIC_VALUE environment variable.
"""
import grpc
from concurrent import futures
import time
import os

from grpc_reflection.v1alpha import reflection
import externalscaler_pb2
import externalscaler_pb2_grpc


class ExternalScalerServicer(externalscaler_pb2_grpc.ExternalScalerServicer):
    """Implementation of the KEDA ExternalScaler gRPC service."""
    
    def __init__(self):
        self.metric_value = int(os.environ.get('METRIC_VALUE', '5'))
        print(f"Scaler initialized with metric value: {self.metric_value}")

    def IsActive(self, request, context):
        """Check if the scaler should be active (has non-zero metrics)."""
        print(f"IsActive called for: {request.name}")
        is_active = self.metric_value > 0
        return externalscaler_pb2.IsActiveResponse(result=is_active)

    def GetMetricSpec(self, request, context):
        """Return the metric specification for scaling decisions."""
        print(f"GetMetricSpec called for: {request.name}")
        metric_spec = externalscaler_pb2.MetricSpec(
            metricName="custom_metric",
            targetSize=1
        )
        return externalscaler_pb2.GetMetricSpecResponse(metricSpecs=[metric_spec])

    def GetMetrics(self, request, context):
        """Return current metric values."""
        # Re-read environment variable to allow dynamic updates
        self.metric_value = int(os.environ.get('METRIC_VALUE', '5'))
        print(f"GetMetrics called for: {request.scaledObjectRef.name}, returning value: {self.metric_value}")
        metric = externalscaler_pb2.MetricValue(
            metricName="custom_metric",
            metricValue=self.metric_value
        )
        return externalscaler_pb2.GetMetricsResponse(metricValues=[metric])

    def StreamIsActive(self, request, context):
        """Stream active status updates (for push-based scaling)."""
        print(f"StreamIsActive called for: {request.name}")
        while context.is_active():
            is_active = self.metric_value > 0
            yield externalscaler_pb2.IsActiveResponse(result=is_active)
            time.sleep(5)


def serve():
    """Start the gRPC server."""
    port = os.environ.get('PORT', '5050')
    server = grpc.server(futures.ThreadPoolExecutor(max_workers=10))
    externalscaler_pb2_grpc.add_ExternalScalerServicer_to_server(
        ExternalScalerServicer(), server
    )
    
    # Enable reflection for debugging with grpcurl
    SERVICE_NAMES = (
        externalscaler_pb2.DESCRIPTOR.services_by_name['ExternalScaler'].full_name,
        reflection.SERVICE_NAME,
    )
    reflection.enable_server_reflection(SERVICE_NAMES, server)
    
    server.add_insecure_port(f'[::]:{port}')
    print(f"External Scaler gRPC server starting on port {port}")
    server.start()
    print(f"Server started successfully, listening on port {port}")
    server.wait_for_termination()


if __name__ == '__main__':
    serve()
