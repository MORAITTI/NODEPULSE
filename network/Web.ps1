# HTTP diagnostics and TLS certificate inspection.

function Show-NpWebsite {
    Show-NpHeading 'HTTP and HTTPS diagnostics'

    $Uri = Read-NpUrl
    $Timeout = $script:NpContext.Options.TimeoutSeconds * 1000

    Write-Host 'Sends an HTTP GET request and follows up to 10 redirects.'
    Write-Host 'The response body is not downloaded intentionally.'
    Write-Host ''

    $Request = [Net.HttpWebRequest]::Create($Uri)
    $Request.Method = 'GET'
    $Request.UserAgent = 'NODEPULSE/2.0'
    $Request.AllowAutoRedirect = $true
    $Request.MaximumAutomaticRedirections = 10
    $Request.Timeout = $Timeout
    $Request.ReadWriteTimeout = $Timeout
    $Request.UseDefaultCredentials = $false

    $Response = $null
    $Timer = [Diagnostics.Stopwatch]::StartNew()

    try {
        try {
            $Response = $Request.GetResponse()
        }
        catch [Net.WebException] {
            if ($null -ne $_.Exception.Response) {
                $Response = $_.Exception.Response
            }
            else {
                throw
            }
        }

        $Timer.Stop()

        [pscustomobject]@{
            RequestedURL = $Uri.AbsoluteUri
            FinalURL = $Response.ResponseUri.AbsoluteUri
            StatusCode = [int]$Response.StatusCode
            StatusDescription = $Response.StatusDescription
            ContentType = $Response.ContentType
            DeclaredContentLength = $Response.ContentLength
            ResponseHeadersTime_ms = [math]::Round($Timer.Elapsed.TotalMilliseconds, 2)
            Server = $Response.Headers['Server']
            Location = $Response.Headers['Location']
        } | Format-List | Out-Host

        Write-Host 'Timing includes connection setup and redirects, but not a full body download.'
        Write-Host 'HTTP 4xx and 5xx are server responses, not necessarily transport failures.'
    }
    catch [Net.WebException] {
        $Timer.Stop()

        [pscustomobject]@{
            URL = $Uri.AbsoluteUri
            TransportStatus = [string]$_.Exception.Status
            Error = $_.Exception.GetBaseException().Message
        } | Format-List | Out-Host

        throw 'The HTTP request did not produce a usable response.'
    }
    finally {
        $Timer.Stop()

        if ($null -ne $Response) {
            $Response.Close()
        }

        $Request.Abort()
    }
}

function Show-NpTls {
    Show-NpHeading 'TLS certificate information'

    $Address = Read-NpTarget
    $Port = Read-NpPort
    $AllowInvalid = $script:NpContext.Options.AllowUntrusted

    if ($script:NpContext.Interactive) {
        $Answer = Read-Host 'Inspect certificates even if validation fails? [y/N]'
        $AllowInvalid = ($Answer -match '^(?i:y|yes)$')
    }

    if ($AllowInvalid) {
        Write-Host 'Untrusted inspection mode is enabled for this connection only.' -ForegroundColor Yellow
        Write-Host 'No application data or credentials will be sent.'
    }

    $State = @{
        CertificateBytes = $null
        PolicyErrors = $null
        ChainStatus = @()
        AllowInvalid = $AllowInvalid
    }

    $CallbackScript = {
        param($Sender, $Certificate, $Chain, $Errors)

        $State.PolicyErrors = [string]$Errors

        if ($null -ne $Certificate) {
            $State.CertificateBytes = $Certificate.GetRawCertData()
        }

        if ($null -ne $Chain) {
            $State.ChainStatus = @(
                foreach ($Status in $Chain.ChainStatus) {
                    '{0}: {1}' -f $Status.Status, $Status.StatusInformation.Trim()
                }
            )
        }

        return (
            $Errors -eq [Net.Security.SslPolicyErrors]::None -or
            $State.AllowInvalid
        )
    }.GetNewClosure()

    $Callback = [Net.Security.RemoteCertificateValidationCallback]$CallbackScript
    $Client = [Net.Sockets.TcpClient]::new()
    $SSL = $null
    $Certificate = $null
    $HandshakeError = $null
    $Protocol = $null
    $Cipher = $null

    try {
        $Task = $Client.ConnectAsync($Address, $Port)

        if (-not $Task.Wait($script:NpContext.Options.TimeoutSeconds * 1000)) {
            throw 'TCP connection timed out.'
        }

        $Task.GetAwaiter().GetResult()

        $Stream = $Client.GetStream()
        $Stream.ReadTimeout = $script:NpContext.Options.TimeoutSeconds * 1000
        $Stream.WriteTimeout = $script:NpContext.Options.TimeoutSeconds * 1000

        $SSL = [Net.Security.SslStream]::new($Stream, $false, $Callback)
        $SSL.ReadTimeout = $Stream.ReadTimeout
        $SSL.WriteTimeout = $Stream.WriteTimeout

        try {
            $SSL.AuthenticateAsClient($Address)
            $Protocol = [string]$SSL.SslProtocol
            $Cipher = '{0}, {1} bits' -f $SSL.CipherAlgorithm, $SSL.CipherStrength
        }
        catch {
            $HandshakeError = $_.Exception.GetBaseException().Message
        }

        if ($null -eq $State.CertificateBytes) {
            if ($HandshakeError) {
                throw $HandshakeError
            }

            throw 'The server did not provide a certificate.'
        }

        $Certificate = [Security.Cryptography.X509Certificates.X509Certificate2]::new(
            [byte[]]$State.CertificateBytes
        )

        $SAN = @(
            $Certificate.Extensions |
                Where-Object { $_.Oid.Value -eq '2.5.29.17' } |
                ForEach-Object { $_.Format($true) }
        ) -join '; '

        $ValidationPassed = (
            $State.PolicyErrors -eq 'None' -and
            [string]::IsNullOrWhiteSpace($HandshakeError)
        )

        [pscustomobject]@{
            Hostname = $Address
            Port = $Port
            Subject = $Certificate.Subject
            Issuer = $Certificate.Issuer
            AlternativeNames = $SAN
            ValidFrom = $Certificate.NotBefore
            ValidUntil = $Certificate.NotAfter
            DaysUntilExpiry = [math]::Floor(
                ($Certificate.NotAfter - (Get-Date)).TotalDays
            )
            Thumbprint = $Certificate.Thumbprint
            ValidationPassed = $ValidationPassed
            PolicyErrors = $State.PolicyErrors
            ChainStatus = ($State.ChainStatus -join '; ')
            NegotiatedTLS = $Protocol
            Cipher = $Cipher
            HandshakeError = $HandshakeError
            UntrustedInspectionAllowed = $AllowInvalid
        } | Format-List | Out-Host

        Write-Host 'Validation uses the local Windows/.NET trust configuration.'
        Write-Host 'Revocation behavior depends on the runtime and its configuration.'
        Write-Host 'A certificate is not trusted merely because it can be displayed.'
    }
    finally {
        if ($null -ne $Certificate) {
            $Certificate.Dispose()
        }

        if ($null -ne $SSL) {
            $SSL.Dispose()
        }

        $Client.Dispose()
    }
}
