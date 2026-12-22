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

`$ENROLLMENT_TOKEN` comes from the Cedana UI (Settings, "Create enrollment token"). It enrolls the
cluster with Cedana Cloud, which is where the nodes get Cedana's images and binaries from, and
lets your organization reach the cluster from your hosted Cedana URL; add
`--set spoke.enrollment.remoteControl=false` to keep it reachable only from inside the cluster.
Checkpoint, restore, policies and the cluster's own UI and API work without Cedana Cloud being
reachable, unless checkpoints are in Cedana's own storage (`cedana://`): nodes write and read that
directly in Cedana's bucket, over HTTPS, with a link for each file that Cedana Cloud signs. A new
node also needs it, to pull Cedana's images.

### Airgapped clusters

A cluster that can't reach Cedana Cloud runs without an enrollment token, from images copied into
your own registry. Checkpoint, restore, policies and the local UI all work; your organization's
hosted URL and `cedana://` storage don't.

1. Write the values that name your copies:

   ```yaml
   # airgapped.yaml
   imageRegistry: ""
   imagePullSecrets: [{name: my-registry}]  # a pull secret in cedana-system
   daemonHelper: {image: {repository: registry.example.com/cedana/cedana-helper}}
   spoke: {image: {repository: registry.example.com/cedana/cedana-propagator}}
   ui: {image: {repository: registry.example.com/cedana/cedana-ui}}
   uninstaller: {image: registry.example.com/alpine/k8s:1.34.0}
   config:
     checkpointDir: s3://bucket/checkpoints  # or any storage of your own
     # The plugins image with the GPU plugin in it. Without GPUs, use cedana-plugins and set
     # pluginsGpuVersion: none, or the nodes try to download the GPU plugin and their setup fails.
     pluginsImage: {repository: registry.example.com/cedana/cedana-plugins-gpu}
   ```

2. On a machine with internet access, log in with an enrollment token (Cedana UI, Settings). One not
   used to enroll a cluster lasts 7 days; create another for the next upgrade.

   ```bash
   docker login registry.cedana.ai -u cedana --password-stdin <<<"$ENROLLMENT_TOKEN"
   ```

3. Copy each image this lists into your registry, from `registry.cedana.ai/cedana/<name>` at the same
   tag (`alpine/k8s` is on Docker Hub). `cedana-plugins-gpu` needs your organization to be entitled to
   GPUs.

   ```bash
   helm template cedana ./cedana-helm -n cedana-system -f airgapped.yaml | grep 'image:' | sort -u
   ```

4. Install with the same values:

   ```bash
   helm install cedana ./cedana-helm --create-namespace -n cedana-system -f airgapped.yaml
   ```

For billing, export the cluster's signed usage from the UI's Billing page and send it to
contact@cedana.ai.

### Token Factory

Token Factory serves the cluster's models through Switchyard, an OpenAI-compatible gateway, and
wakes and parks them by demand from checkpoints. The spoke runs it with `values-token-factory.yaml`,
which also installs the NVIDIA Dynamo platform the models run on. Your organization's agreement must
include it: without, the spoke starts no model. A model wakes on any GPU node, so
set `spoke.storage` to storage every node reaches.

```bash
helm install cedana ./cedana-helm -n cedana-system --create-namespace \
  -f cedana-helm/values-token-factory.yaml --set spoke.storage=s3://bucket/dir \
  --set spoke.enrollment.token=$ENROLLMENT_TOKEN
```

On k3s (started after the NVIDIA container toolkit is installed, with `--default-runtime nvidia`)
add `-f cedana-helm/values-k3s.yaml` and
`--set tokenFactory.switchyard.service.type=NodePort --set tokenFactory.switchyard.service.nodePort=30400`;
the gateway then listens on `http://<node IP>:30400`.

Behind a Hugging Face mirror or a private registry, set `tokenFactory.huggingface.endpoint` and
`tokenFactory.engines.sglang.image` / `tokenFactory.engines.vllm.image` (list the same images under
`tokenFactory.enginePrepull.images`), and `tokenFactory.loopImage` for improvement loop runners (an image
with the runner's requirements installed). `tokenFactory.huggingface.tokenSecret.name` (key
`tokenFactory.huggingface.tokenSecret.key`, default `token`) names an existing Secret whose hub token
the spoke uses for gated repos.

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
helm install cedana ./cedana-helm -n cedana-system --create-namespace \
  --set spoke.enrollment.token=$ENROLLMENT_TOKEN \
  --set-string daemonHelper.nodeSelector."cedana\.ai/enabled"=true
```

#### EKS Pod Identity for S3 checkpoints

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
and installs the node's plugins from the registry the spoke serves: a new or upgraded helper waits up
to five minutes for the spoke to answer before it sets the node up, then goes on with the plugins the
node has. The spoke serves the cluster's API over HTTPS (8090) and gRPC (8091), with a certificate of its own CA (the `cedana-spoke-ca` ConfigMap), on the `cedana-spoke` Service.
Its state (its database and keys, and the binaries it keeps for the nodes) is on a
PersistentVolumeClaim (`spoke.persistence`, 4Gi); set `spoke.persistence.enabled=false` to keep it in
an emptyDir, lost with the pod, instead. The nodes' logs and traces
never leave the cluster: the spoke keeps them on the same volume for 30 days, within
`spoke.telemetry.maxSize` (2Gi), the oldest hours deleted first. `spoke.storage` is the
cluster's checkpoint storage (e.g. `s3://bucket/dir`); empty, each node keeps checkpoints in
`config.checkpointDir` (`/tmp` by default, on that node alone).

Callers present a Kubernetes token, and RBAC on the API group `cedana.ai` decides what they may
do (`spoke.auth=none` turns the checks off). The chart installs these ClusterRoles:

- `cedana-viewer`: read clusters, nodes, workloads, checkpoints, operations, policies, usage, logs and releases, and Token Factory's models, contracts, consumers, providers, rollouts and trainers. Part of the built-in `view` role.
- `cedana-editor`: the above, plus checkpoint, restore, delete checkpoints and operations, manage policies, manage Token Factory's models, contracts, consumers, rollouts and trainers, and chat with models. Part of `edit`.
- `cedana-admin`: everything, including picking the nodes' release and Token Factory's providers, consumers' keys and captured calls. Part of `admin`, and bound to the group `cedana:admins`.
- `cedana-node`: lets the helper connect to the spoke; bound to the helper's ServiceAccount.

The chart also binds `cedana-viewer` to the group `cedana:support`: Cedana's staff, with a
short-lived support token Cedana Cloud issues for your organization, can read (never change) the
cluster through its gateway while `spoke.enrollment.remoteControl` is on (the default). Set
`spoke.enrollment.support=false` to leave the binding out.

#### Releases and upgrades

The cluster runs one Cedana release: the helper image's (`daemonHelper.image.tag`), with each plugin
at the version under `config` (`pluginsCriuVersion`, `pluginsGpuVersion`, ...), any of which you can
override. An admin (`cedana-admin`) can move the nodes to another release from the UI's Settings
page, or follow the `stable` channel there to take each new release as it is published. The spoke
keeps the pick in the ConfigMap `cedana-spoke-release` and gives each node the release's `cedana`
and plugins, from Cedana Cloud's registry through the spoke, only once no Cedana workload runs on
it, so a running workload never has its plugins replaced under it. A picked release brings its own
plugin versions; a plugin the chart turns off (`pluginsGpuVersion: none`, no streams) stays off.

The spoke, helper, UI and Switchyard images change only with `helm upgrade`. An upgrade to a chart
that names another release makes the nodes run that release again, over an earlier pick.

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

The uninstaller removes Cedana from the nodes and what the chart and the spoke created, the spoke's
volume and so the cluster's history included. Checkpoints stay in their storage. So do your own
resources and their definitions, `policies.cedana.ai` and, with Token Factory, `models.cedana.ai`,
`contracts.cedana.ai`, `consumers.cedana.ai`, `providers.cedana.ai`, `rollouts.cedana.ai` and
`trainers.cedana.ai`: `kubectl delete crd <name>` removes one with every resource of it. The namespace
stays too; if you made it with `--create-namespace`, delete it with
`kubectl delete namespace cedana-system`.

An enrolled cluster also removes itself from Cedana Cloud first (a pre-delete hook runs
`spoke deregister`): Cedana lists it as removed, with its usage kept, and installing it again with
the same enrollment token enrolls it again. The hook gives up on Cedana Cloud after 10 seconds and
still succeeds; only a hook pod that cannot start within a minute (its image cannot be pulled)
fails the uninstall. `helm uninstall --no-hooks` then skips it, and the uninstaller too, which is
also a hook: Cedana stays on the nodes, and the cluster has to be removed from Settings in the Cedana
UI. A cluster that is gone without being uninstalled is removed
there too; installed again, it needs a new enrollment token.
