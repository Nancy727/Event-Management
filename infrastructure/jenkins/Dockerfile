# Jenkins LTS pre-configured for the Sintu Decorators pipeline:
# plugins, Trivy, SSH client, admin user and the pipeline job (JCasC).
FROM jenkins/jenkins:lts-jdk17

USER root
RUN apt-get update \
 && apt-get install -y --no-install-recommends openssh-client curl ca-certificates \
 && curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sh -s -- -b /usr/local/bin \
 && rm -rf /var/lib/apt/lists/*
USER jenkins

ENV JAVA_OPTS="-Djenkins.install.runSetupWizard=false -Xmx512m" \
    CASC_JENKINS_CONFIG=/usr/share/jenkins/ref/casc.yaml

RUN jenkins-plugin-cli --plugins \
    workflow-aggregator git timestamper configuration-as-code job-dsl ws-cleanup

COPY casc.yaml /usr/share/jenkins/ref/casc.yaml
