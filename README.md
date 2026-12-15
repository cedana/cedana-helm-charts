# Cedana Helm Charts

Repository with a collection of helm charts officially maintained to deploy Cedana, on a
Kubernetes cluster.

## cedana-helm

Chart for installing the spoke (one per cluster, serving the cluster's Cedana API) and the cedana
daemon (the helper, on every node).

### Installation

Currently you can install the chart using this repo or you can use the oci repository.

```bash
# clone the repo
git clone https://github.com/cedana/cedana-helm-charts --depth 1

# install from local chart files
helm install cedana ./cedana-helm-charts/cedana-helm --create-namespace -n cedana-system \
--set spoke.enrollment.token=$ENROLLMENT_TOKEN

# alternatively, you can use the OCI repo
helm install cedana oci://registry-1.docker.io/cedana/cedana-helm --create-namespace -n cedana-system \
--set spoke.enrollment.token=$ENROLLMENT_TOKEN

# To install cedana on CPU only nodes
helm install cedana oci://registry-1.docker.io/cedana/cedana-helm --create-namespace -n cedana-system \
--set spoke.enrollment.token=$ENROLLMENT_TOKEN \
--set config.pluginsGpuVersion=none
```

`$ENROLLMENT_TOKEN` comes from the Cedana UI (Clusters, "Create enrollment token"). It enrolls the
cluster with Cedana Cloud, which is where the nodes get Cedana's images and binaries from; add
`--set spoke.enrollment.remoteControl=true` to reach the cluster from your hosted Cedana URL.
Checkpoint, restore, policies and the cluster's own UI and API work without Cedana Cloud being
reachable.

### Token Factory

Token Factory runs inference in the cluster with no hosted propagator: the `cedana-token-factory` chart
(the spoke with its UI, the Switchyard gateway and the NVIDIA Dynamo platform) in
`cedana-token-factory`, and `cedana-helm` with `values-token-factory.yaml`, which points the nodes
at the spoke. Install `cedana-token-factory` first: node setup looks up its spoke Service.

Checkpoints go through CSX, so every GPU node needs the same shared directory (e.g. an NFS
mount) at `$SHARED_DIR`; on a single node any local directory works. `$TOKEN` is your Cedana API
key and `$CEDANA_URL` your Cedana URL: nodes present the key to the spoke, and the two log in to
`registry.cedana.ai`, which serves the private images. A released chart pins the plugins image;
from main, set `config.pluginsImage.tag` to the tag of the cedana build the helper runs.

```bash
helm install cedana-token-factory ./cedana-token-factory -n cedana-token-factory --create-namespace \
  --set clusterId=$CLUSTER_ID --set agentToken=$TOKEN --set url=$CEDANA_URL

helm install cedana ./cedana-helm -n cedana-system --create-namespace \
  -f cedana-helm/values-token-factory.yaml \
  --set config.authToken=$TOKEN --set config.clusterId=$CLUSTER_ID --set csx.nfsPath=$SHARED_DIR \
  --set config.url=$CEDANA_URL
```

On k3s add `-f cedana-helm/values-k3s.yaml` to cedana-helm and
`--set switchyard.service.type=NodePort --set switchyard.service.nodePort=30400` to
cedana-token-factory; the gateway then listens on `http://<node IP>:30400`.

Behind a Hugging Face mirror or a private registry, set `huggingface.endpoint` and
`engines.sglang.image` / `engines.vllm.image` on cedana-token-factory (list the same images under
`enginePrepull.images`). `huggingface.tokenSecret.name` (key `huggingface.tokenSecret.key`,
default `token`) names an existing Secret whose hub token the spoke uses for gated repos.

### Configuration Options

#### CRIU Device Plugins

The CRIU `nvidia-dev` and `infiniband` plugins are installed on every node by default.
They let CRIU checkpoint processes holding open `/dev/nvidia*` (e.g. NVML users) or
`/dev/infiniband/*` fds, and are inert on nodes without those devices. They follow
`config.pluginsCriuVersion`. To opt out (the plugin is removed from the node):

```bash
--set config.pluginsCriuNvidiaDev=false
--set config.pluginsCriuInfiniband=false
```

#### Restricting Cedana to Specific Nodes

By default the Cedana helper runs on every node in the cluster. To limit it to a
specific set of nodes, label those nodes and set a matching `nodeSelector`:

- Label the nodes you want Cedana to run on:
```bash
kubectl label nodes <node-name> cedana.ai/enabled=true
```

- Set the selector at install time (or in a values override):
```bash
helm install cedana ./cedana-helm \
  --set daemonHelper.nodeSelector."cedana\.ai/enabled"=true
```

## EKS Pod Identity for S3 checkpoints

The helper and health-check DaemonSets use a dedicated `cedana-helper` ServiceAccount. The chart does not install the EKS Pod Identity Agent, create IAM roles or policies, or create Pod Identity associations.

1. Install the EKS Pod Identity Agent add-on on the cluster.
2. Create an IAM role with a least-privilege policy for the checkpoint bucket. Typical permissions are `s3:ListBucket` on the bucket and `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, `s3:AbortMultipartUpload`, and multipart-list permissions on the checkpoint prefix.
3. Associate that role with the chart namespace and the `cedana-helper` ServiceAccount.
4. Install or upgrade with:

```yaml
config:
  checkpointDir: s3://my-checkpoint-bucket/cedana
  awsCredentialsMode: eksPodIdentity
  awsRegion: us-east-1

daemonHelper:
  serviceAccount:
    create: true
    name: cedana-helper
    automount: false
    annotations: {}
```

To use an externally managed ServiceAccount, set `daemonHelper.serviceAccount.create: false` and provide its non-empty `name`. Use `config.awsCredentialsMode: ambient` for IRSA, node roles, or other AWS default-chain credential sources. Static mode remains the default and continues to read `config.awsAccessKeyId` and `config.awsSecretAccessKey`.

#### Spoke

Each cluster runs one spoke. The helper on every node holds a gRPC stream open to it (port 8091),
and it serves the cluster's API over HTTP (8090) and gRPC (8091) on the `cedana-spoke` Service.
Its state is one file on a PersistentVolumeClaim (`spoke.persistence`); set
`spoke.persistence.enabled=false` to keep it in an emptyDir instead. `spoke.storage` is the
cluster's checkpoint storage (e.g. `s3://bucket/dir`); empty, each node keeps checkpoints in its
own directory.

Callers present a Kubernetes token, and RBAC on the API group `cedana.ai` decides what they may
do (`spoke.auth=none` turns the checks off). The chart installs these ClusterRoles:

- `cedana-viewer`: read clusters, nodes, workloads, checkpoints, operations and policies. Part of the built-in `view` role.
- `cedana-editor`: the above, plus checkpoint, restore, delete checkpoints and operations, and manage policies. Part of `edit`.
- `cedana-admin`: everything, including checkpoint files. Part of `admin`, and bound to the group `cedana:admins`.
- `cedana-node`: lets the helper connect to the spoke; bound to the helper's ServiceAccount.

#### Shared Memory (SHM) Configuration

For workloads that require large shared memory, you can optionally increase the `/dev/shm` size on all nodes:

```bash
# Enable SHM configuration with default 10G size
helm install cedana ./cedana-helm-charts/cedana-helm --create-namespace -n cedana-system \
--set spoke.enrollment.token=$ENROLLMENT_TOKEN \
--set hostConfig.shmConfig.enabled=true

# Customize SHM size (e.g., 20G)
helm install cedana ./cedana-helm-charts/cedana-helm --create-namespace -n cedana-system \
--set spoke.enrollment.token=$ENROLLMENT_TOKEN \
--set hostConfig.shmConfig.enabled=true \
--set hostConfig.shmConfig.size="20G"
```

### Usage

See https://docs.cedana.ai/get-started/using-the-cedana-platform for usage instructions with the Cedana Platform!

### Examples

You can find samples on the Cedana Platform or check out the [cedana-samples](https://github.com/cedana/cedana-samples) for example spec files.

### Security

If you want to use our tools, but have specific security requirements reach out and let us know
about it.

- Daemonset requires privilege escalation for daemon container, and it updates the host directly with
  required dependencies and our cedana-daemon application.
- The spoke requires access to all pods to be able to list, checkpoint and restore them.
- SHM configuration requires privileged access to modify host filesystem and mount points.

### Uninstallation

To uninstall completely, simply run:

```bash
helm uninstall cedana -n cedana-system
```
