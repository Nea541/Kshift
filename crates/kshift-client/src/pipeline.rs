use contract::v1;
use std::time::Duration;

use crate::{ClientError, KshiftClient};

impl KshiftClient {
    /// Read the unified delivery-pipeline verdict for one authorized anchor.
    pub async fn get_delivery_pipeline(
        &self,
        input: v1::GetDeliveryPipelineRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::GetDeliveryPipelineResponse, ClientError> {
        let token = self.required_token().await?;
        let timeout = self.config.effective_deadline(deadline);
        let request = self.request(input, timeout, &token)?;
        let mut client = self.pipeline_service.clone();
        let response = tokio::time::timeout(timeout, client.get_delivery_pipeline(request))
            .await
            .map_err(|_| ClientError::DeadlineExceeded)??;
        Ok(response.into_inner())
    }
}
