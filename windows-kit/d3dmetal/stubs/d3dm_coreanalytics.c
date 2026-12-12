// Stands in for CoreAnalytics (private on iOS); D3DMetal only sends telemetry through it.
// ponytail: telemetry no-op; D3DMetal only sends analytics events through it.
void AnalyticsSendEventLazy(void *name, void *block) {}
