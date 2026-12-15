# Модуль синтетических заглушек метаданных для Normalize-ConfigurationDump.ps1
# Подключается после New-StubGuidList / Get-SyntheticEnumMetadataXml.
#
# При добавлении типа: ветка в Get-SyntheticMetadataBodyXml и ключ в $script:MdTypeToFolder (Normalize).
# Для типа без заглушки добавьте имя в UNSTUBBABLE_MD_TAGS в configdump.sync (git-добор).

function Get-XrStandardAttributeCommon {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$FillChecking = 'DontCheck',
        [string]$TypeReductionMode = 'TransformValues'
    )
    # Свойства, ограниченные версией формата, — только если целевой формат их допускает.
    $fmt = if ($script:DumpFormatVersion) { [string]$script:DumpFormatVersion } else { Get-ConfigDumpDefaultDumpFormatVersion }
    $trmLine = ''
    if (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmt -PropertyName 'TypeReductionMode') {
        $trmLine = "`r`n`t`t`t`t`t<xr:TypeReductionMode>$TypeReductionMode</xr:TypeReductionMode>"
    }
    @"
				<xr:StandardAttribute name="$Name">
					<xr:LinkByType/>
					<xr:FillChecking>$FillChecking</xr:FillChecking>
					<xr:MultiLine>false</xr:MultiLine>
					<xr:FillFromFillingValue>false</xr:FillFromFillingValue>
					<xr:CreateOnInput>Auto</xr:CreateOnInput>$trmLine
					<xr:MaxValue xsi:nil="true"/>
					<xr:ToolTip/>
					<xr:ExtendedEdit>false</xr:ExtendedEdit>
					<xr:Format/>
					<xr:ChoiceForm/>
					<xr:QuickChoice>Auto</xr:QuickChoice>
					<xr:ChoiceHistoryOnInput>Auto</xr:ChoiceHistoryOnInput>
					<xr:EditFormat/>
					<xr:PasswordMode>false</xr:PasswordMode>
					<xr:DataHistory>Use</xr:DataHistory>
					<xr:MarkNegatives>false</xr:MarkNegatives>
					<xr:MinValue xsi:nil="true"/>
					<xr:Synonym/>
					<xr:Comment/>
					<xr:FullTextSearch>Use</xr:FullTextSearch>
					<xr:ChoiceParameterLinks/>
					<xr:FillValue xsi:nil="true"/>
					<xr:Mask/>
					<xr:ChoiceParameters/>
				</xr:StandardAttribute>
"@
}

function Get-SynonymRuOneLine {
    param([string]$EscapedName)
    @"
			<Synonym>
				<v8:item>
					<v8:lang>ru</v8:lang>
					<v8:content>$EscapedName</v8:content>
				</v8:item>
			</Synonym>
"@
}

function Get-GeneratedTypePair {
    param([string]$TypeName, [string]$Category, [string]$TypeId, [string]$ValueId)
    @"
			<xr:GeneratedType name="$TypeName" category="$Category">
				<xr:TypeId>$TypeId</xr:TypeId>
				<xr:ValueId>$ValueId</xr:ValueId>
			</xr:GeneratedType>
"@
}

# Блоки <Dimension>/<Resource>/<Attribute> из эталонного XML регистра (с новыми GUID).
# Заглушка регистра с одним «Ключ»/«Значение» ломает ссылки задач на измерения
# (AddressingDimension>InformationRegister.X.Dimension.Y — «Неизвестный объект
# метаданных»). При наличии эталона берём полный состав измерений/ресурсов.
function Get-ReferenceRegisterChildObjectsXml {
    param(
        [Parameter(Mandatory)][string]$MdTag,
        [Parameter(Mandatory)][string]$ObjName,
        [string]$ReferenceConfigurationRoot = '',
        [string]$MainConfigurationReferenceRoot = ''
    )
    if (-not $script:MdTypeToFolder.ContainsKey($MdTag)) { return '' }
    $folder = $script:MdTypeToFolder[$MdTag]
    foreach ($rootRaw in @($ReferenceConfigurationRoot, $MainConfigurationReferenceRoot)) {
        if ([string]::IsNullOrWhiteSpace($rootRaw)) { continue }
        $root = [System.IO.Path]::GetFullPath($rootRaw.Trim())
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $fp = [System.IO.Path]::Combine($root, $folder, "$ObjName.xml")
        if (-not (Test-Path -LiteralPath $fp)) { continue }
        try {
            $raw = [System.IO.File]::ReadAllText($fp, [System.Text.UTF8Encoding]::new($false))
        }
        catch {
            continue
        }
        $blocks = [System.Collections.Generic.List[string]]::new()
        foreach ($tag in @('Resource', 'Dimension', 'Attribute')) {
            foreach ($m in [regex]::Matches($raw, "(?s)<$tag\s+uuid=`"[^`"]*`"[^>]*>.*?</$tag>")) {
                $blocks.Add($m.Value) | Out-Null
            }
        }
        if ($blocks.Count -eq 0) { continue }
        $joined = ($blocks -join "`r`n")
        return (Rewrite-StubGuidsInMetadataFragment -Fragment $joined)
    }
    return ''
}

function Get-SyntheticMetadataBodyXml {
    param(
        [Parameter(Mandatory)][string]$MdTag,
        [Parameter(Mandatory)][string]$ObjName,
        [ValidateSet('String', 'Boolean')]
        [string]$ConstantStubScalar = 'String',
        [string]$ReferenceConfigurationRoot = '',
        [string]$MainConfigurationReferenceRoot = '',
        [string]$DumpRootFull = ''
    )
    $e = [System.Security.SecurityElement]::Escape($ObjName)
    $hdr = Get-MetaDataObjectFileHeader
    $syn = Get-SynonymRuOneLine -EscapedName $e

    switch ($MdTag) {
        'Document' {
            return (Get-SyntheticDocumentMetadataXml -ObjName $ObjName -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot -DumpRootFull $DumpRootFull)
        }
        'Catalog' {
            return (Get-SyntheticCatalogMetadataXml -ObjName $ObjName -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot -DumpRootFull $DumpRootFull)
        }
        'Enum' {
            return (Get-SyntheticEnumMetadataXml -ObjName $ObjName -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot)
        }
    }

    $g = New-StubGuidList 32

    switch ($MdTag) {
        'Constant' {
            $t0 = Get-GeneratedTypePair "ConstantManager.$e" 'Manager' $g[0] $g[1]
            $t1 = Get-GeneratedTypePair "ConstantValueManager.$e" 'ValueManager' $g[2] $g[3]
            $t2 = Get-GeneratedTypePair "ConstantValueKey.$e" 'ValueKey' $g[4] $g[5]
            if ($ConstantStubScalar -eq 'Boolean') {
                $typeBlock = @"
			<Type>
				<v8:Type>xs:boolean</v8:Type>
			</Type>
"@
            }
            else {
                $typeBlock = @"
			<Type>
				<v8:Type>xs:string</v8:Type>
				<v8:StringQualifiers>
					<v8:Length>500</v8:Length>
					<v8:AllowedLength>Variable</v8:AllowedLength>
				</v8:StringQualifiers>
			</Type>
"@
            }
            return @"
$hdr
	<Constant uuid="$($g[6])">
		<InternalInfo>
$t0$t1$t2
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
$typeBlock
			<UseStandardCommands>false</UseStandardCommands>
			<DefaultForm/>
			<ExtendedPresentation/>
			<Explanation/>
			<PasswordMode>false</PasswordMode>
			<Format/>
			<EditFormat/>
			<ToolTip/>
			<MarkNegatives>false</MarkNegatives>
			<Mask/>
			<MultiLine>false</MultiLine>
			<ExtendedEdit>false</ExtendedEdit>
			<MinValue xsi:nil="true"/>
			<MaxValue xsi:nil="true"/>
			<FillChecking>DontCheck</FillChecking>
			<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
			<ChoiceParameterLinks/>
			<ChoiceParameters/>
			<QuickChoice>Auto</QuickChoice>
			<ChoiceForm/>
			<LinkByType/>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<DataLockControlMode>Managed</DataLockControlMode>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
	</Constant>
</MetaDataObject>
"@
        }
        'SessionParameter' {
            return @"
$hdr
	<SessionParameter uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Type>
				<v8:Type>xs:string</v8:Type>
				<v8:StringQualifiers>
					<v8:Length>500</v8:Length>
					<v8:AllowedLength>Variable</v8:AllowedLength>
				</v8:StringQualifiers>
			</Type>
		</Properties>
	</SessionParameter>
</MetaDataObject>
"@
        }
        'CommonModule' {
            return @"
$hdr
	<CommonModule uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Global>false</Global>
			<ClientManagedApplication>false</ClientManagedApplication>
			<Server>true</Server>
			<ExternalConnection>false</ExternalConnection>
			<ClientOrdinaryApplication>false</ClientOrdinaryApplication>
			<ServerCall>true</ServerCall>
			<Privileged>false</Privileged>
			<ReturnValuesReuse>DontUse</ReturnValuesReuse>
		</Properties>
	</CommonModule>
</MetaDataObject>
"@
        }
        'DefinedType' {
            $t0 = Get-GeneratedTypePair "DefinedType.$e" 'DefinedType' $g[0] $g[1]
            return @"
$hdr
	<DefinedType uuid="$($g[2])">
		<InternalInfo>
$t0
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Type>
				<v8:Type>xs:string</v8:Type>
				<v8:StringQualifiers>
					<v8:Length>500</v8:Length>
					<v8:AllowedLength>Variable</v8:AllowedLength>
				</v8:StringQualifiers>
			</Type>
		</Properties>
	</DefinedType>
</MetaDataObject>
"@
        }
        'Language' {
            return @"
$hdr
	<Language uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<LanguageCode>ru</LanguageCode>
		</Properties>
	</Language>
</MetaDataObject>
"@
        }
        'Role' {
            return @"
$hdr
	<Role uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
		</Properties>
	</Role>
</MetaDataObject>
"@
        }
        'Subsystem' {
            $fmtSub = if ($script:DumpFormatVersion) { [string]$script:DumpFormatVersion } else { Get-ConfigDumpDefaultDumpFormatVersion }
            $useOneCmd = ''
            if (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmtSub -PropertyName 'UseOneCommand') {
                $useOneCmd = "`r`n`t`t`t<UseOneCommand>false</UseOneCommand>"
            }
            return @"
$hdr
	<Subsystem uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<IncludeInCommandInterface>false</IncludeInCommandInterface>$useOneCmd
			<Explanation/>
			<Picture/>
			<Content/>
		</Properties>
	</Subsystem>
</MetaDataObject>
"@
        }
        'FunctionalOption' {
            # Хранение — константа с тем же именем (типовой паттерн 1С); константу создаёт Write-SyntheticMetadataStub до записи ФО.
            return @"
$hdr
	<FunctionalOption uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Location>Constant.$e</Location>
			<PrivilegedGetMode>true</PrivilegedGetMode>
			<Content/>
		</Properties>
	</FunctionalOption>
</MetaDataObject>
"@
        }
        'FunctionalOptionsParameter' {
            return @"
$hdr
	<FunctionalOptionsParameter uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Use/>
		</Properties>
	</FunctionalOptionsParameter>
</MetaDataObject>
"@
        }
        'CommonPicture' {
            return @"
$hdr
	<CommonPicture uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<AvailabilityForChoice>false</AvailabilityForChoice>
			<AvailabilityForAppearance>false</AvailabilityForAppearance>
		</Properties>
	</CommonPicture>
</MetaDataObject>
"@
        }
        'StyleItem' {
            # Литерал цвета: вложенный style: в заглушке снова ломает XDTO при отсутствии целевого StyleItem.
            return @"
$hdr
	<StyleItem uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Type>Color</Type>
			<Value xsi:type="v8ui:Color">#E0E0E0</Value>
		</Properties>
	</StyleItem>
</MetaDataObject>
"@
        }
        'CommonForm' {
            return @"
$hdr
	<CommonForm uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<FormType>Managed</FormType>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<UsePurposes>
				<v8:Value xsi:type="app:ApplicationUsePurpose">PlatformApplication</v8:Value>
			</UsePurposes>
			<UseStandardCommands>false</UseStandardCommands>
			<ExtendedPresentation/>
			<Explanation/>
		</Properties>
	</CommonForm>
</MetaDataObject>
"@
        }
        'CommonTemplate' {
            return @"
$hdr
	<CommonTemplate uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<TemplateType>TextDocument</TemplateType>
		</Properties>
	</CommonTemplate>
</MetaDataObject>
"@
        }
        'CommandGroup' {
            return @"
$hdr
	<CommandGroup uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Representation>Auto</Representation>
			<ToolTip/>
			<Picture/>
			<Category>ActionsPanel</Category>
		</Properties>
	</CommandGroup>
</MetaDataObject>
"@
        }
        'CommonCommand' {
            return @"
$hdr
	<CommonCommand uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Group>FormCommandBarImportant</Group>
			<Representation>Auto</Representation>
			<ToolTip/>
			<Picture/>
			<Shortcut/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<CommandParameterType/>
			<ParameterUseMode>Single</ParameterUseMode>
			<ModifiesData>false</ModifiesData>
			<OnMainServerUnavalableBehavior>Auto</OnMainServerUnavalableBehavior>
		</Properties>
	</CommonCommand>
</MetaDataObject>
"@
        }
        'CommonAttribute' {
            return @"
$hdr
	<CommonAttribute uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Type>
				<v8:Type>xs:string</v8:Type>
				<v8:StringQualifiers>
					<v8:Length>150</v8:Length>
					<v8:AllowedLength>Variable</v8:AllowedLength>
				</v8:StringQualifiers>
			</Type>
			<PasswordMode>false</PasswordMode>
			<Format/>
			<EditFormat/>
			<ToolTip/>
			<MarkNegatives>false</MarkNegatives>
			<Mask/>
			<MultiLine>false</MultiLine>
			<ExtendedEdit>false</ExtendedEdit>
			<MinValue xsi:nil="true"/>
			<MaxValue xsi:nil="true"/>
			<FillFromFillingValue>false</FillFromFillingValue>
			<FillValue xsi:nil="true"/>
			<FillChecking>DontCheck</FillChecking>
			<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
			<ChoiceParameterLinks/>
			<ChoiceParameters/>
			<QuickChoice>Auto</QuickChoice>
			<CreateOnInput>Auto</CreateOnInput>
			<ChoiceForm/>
			<LinkByType/>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<Content/>
		</Properties>
	</CommonAttribute>
</MetaDataObject>
"@
        }
        'DataProcessor' {
            $t0 = Get-GeneratedTypePair "DataProcessorObject.$e" 'Object' $g[0] $g[1]
            $t1 = Get-GeneratedTypePair "DataProcessorManager.$e" 'Manager' $g[2] $g[3]
            return @"
$hdr
	<DataProcessor uuid="$($g[4])">
		<InternalInfo>
$t0$t1
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<DefaultForm/>
			<AuxiliaryForm/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<ExtendedPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects/>
	</DataProcessor>
</MetaDataObject>
"@
        }
        'Report' {
            $t0 = Get-GeneratedTypePair "ReportObject.$e" 'Object' $g[0] $g[1]
            $t1 = Get-GeneratedTypePair "ReportManager.$e" 'Manager' $g[2] $g[3]
            return @"
$hdr
	<Report uuid="$($g[4])">
		<InternalInfo>
$t0$t1
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<DefaultForm/>
			<AuxiliaryForm/>
			<MainDataCompositionSchema/>
			<DefaultSettingsForm/>
			<AuxiliarySettingsForm/>
			<DefaultVariantForm/>
			<VariantsStorage/>
			<SettingsStorage/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<ExtendedPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects/>
	</Report>
</MetaDataObject>
"@
        }
        'ScheduledJob' {
            return @"
$hdr
	<ScheduledJob uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<MethodName/>
			<Description/>
			<Key>$e</Key>
			<Use>false</Use>
			<Predefined>false</Predefined>
			<RestartCountOnFailure>3</RestartCountOnFailure>
			<RestartIntervalOnFailure>10</RestartIntervalOnFailure>
		</Properties>
	</ScheduledJob>
</MetaDataObject>
"@
        }
        'EventSubscription' {
            return @"
$hdr
	<EventSubscription uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Source/>
			<Event>OnWrite</Event>
			<Handler/>
		</Properties>
	</EventSubscription>
</MetaDataObject>
"@
        }
        'DocumentNumerator' {
            return @"
$hdr
	<DocumentNumerator uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<NumberType>String</NumberType>
			<NumberLength>11</NumberLength>
			<NumberAllowedLength>Variable</NumberAllowedLength>
			<NumberPeriodicity>Nonperiodical</NumberPeriodicity>
			<CheckUnique>false</CheckUnique>
		</Properties>
	</DocumentNumerator>
</MetaDataObject>
"@
        }
        'FilterCriterion' {
            $t0 = Get-GeneratedTypePair "FilterCriterionManager.$e" 'Manager' $g[0] $g[1]
            $t1 = Get-GeneratedTypePair "FilterCriterionList.$e" 'List' $g[2] $g[3]
            return @"
$hdr
	<FilterCriterion uuid="$($g[4])">
		<InternalInfo>
$t0$t1
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Type>
				<v8:Type>xs:string</v8:Type>
				<v8:StringQualifiers>
					<v8:Length>500</v8:Length>
					<v8:AllowedLength>Variable</v8:AllowedLength>
				</v8:StringQualifiers>
			</Type>
		</Properties>
	</FilterCriterion>
</MetaDataObject>
"@
        }
        'SettingsStorage' {
            $t0 = Get-GeneratedTypePair "SettingsStorageManager.$e" 'Manager' $g[0] $g[1]
            return @"
$hdr
	<SettingsStorage uuid="$($g[2])">
		<InternalInfo>
$t0
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<DefaultSaveForm/>
			<DefaultLoadForm/>
			<AuxiliarySaveForm/>
			<AuxiliaryLoadForm/>
		</Properties>
		<ChildObjects/>
	</SettingsStorage>
</MetaDataObject>
"@
        }
        'WSReference' {
            $t0 = Get-GeneratedTypePair "WSReferenceManager.$e" 'Manager' $g[0] $g[1]
            return @"
$hdr
	<WSReference uuid="$($g[2])">
		<InternalInfo>
$t0
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<LocationURL/>
		</Properties>
	</WSReference>
</MetaDataObject>
"@
        }
        'IntegrationService' {
            $t0 = Get-GeneratedTypePair "IntegrationServiceManager.$e" 'Manager' $g[0] $g[1]
            return @"
$hdr
	<IntegrationService uuid="$($g[2])">
		<InternalInfo>
$t0
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<ExternalIntegrationServiceAddress/>
		</Properties>
		<ChildObjects/>
	</IntegrationService>
</MetaDataObject>
"@
        }
        'XDTOPackage' {
            return @"
$hdr
	<XDTOPackage uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Namespace>http://v8.1c.ru/stub/$e</Namespace>
		</Properties>
	</XDTOPackage>
</MetaDataObject>
"@
        }
        'HTTPService' {
            $rootToken = 'stub-' + ([regex]::Replace($ObjName, '[^0-9A-Za-z_]', ''))
            if ($rootToken.Length -le 5) {
                $rootHex = ([regex]::Replace([string]$g[0], '[^0-9A-Za-z]', ''))
                if ($rootHex.Length -gt 8) { $rootHex = $rootHex.Substring(0, 8) }
                $rootToken = 'stub-' + $rootHex
            }
            return @"
$hdr
	<HTTPService uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<RootURL>$rootToken</RootURL>
			<ReuseSessions>AutoUse</ReuseSessions>
			<SessionMaxAge>20</SessionMaxAge>
		</Properties>
		<ChildObjects/>
	</HTTPService>
</MetaDataObject>
"@
        }
        'WebService' {
            return @"
$hdr
	<WebService uuid="$($g[0])">
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<Namespace>http://v8.1c.ru/stub/$e</Namespace>
			<XDTOPackages>
				<xr:Item>
					<xr:Presentation/>
					<xr:CheckState>0</xr:CheckState>
					<xr:Value xsi:type="xs:string">http://v8.1c.ru/8.1/data/core</xr:Value>
				</xr:Item>
			</XDTOPackages>
			<DescriptorFileName>$e.1cws</DescriptorFileName>
			<ReuseSessions>DontUse</ReuseSessions>
			<SessionMaxAge>20</SessionMaxAge>
		</Properties>
		<ChildObjects>
			<Operation uuid="$($g[1])">
				<Properties>
					<Name>Ping</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Ping</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<XDTOReturningValueType>xs:string</XDTOReturningValueType>
					<Nillable>true</Nillable>
					<Transactioned>false</Transactioned>
					<ProcedureName>Ping</ProcedureName>
					<DataLockControlMode>Managed</DataLockControlMode>
				</Properties>
				<ChildObjects/>
			</Operation>
		</ChildObjects>
	</WebService>
</MetaDataObject>
"@
        }
        'Sequence' {
            $t0 = Get-GeneratedTypePair "SequenceRecord.$e" 'Record' $g[0] $g[1]
            $t1 = Get-GeneratedTypePair "SequenceManager.$e" 'Manager' $g[2] $g[3]
            $t2 = Get-GeneratedTypePair "SequenceRecordSet.$e" 'RecordSet' $g[4] $g[5]
            $dim = @"
			<Dimension uuid="$($g[8])">
				<Properties>
					<Name>Измерение</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Измерение</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:string</v8:Type>
						<v8:StringQualifiers>
							<v8:Length>100</v8:Length>
							<v8:AllowedLength>Variable</v8:AllowedLength>
						</v8:StringQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<Indexing>DontIndex</Indexing>
					<FullTextSearch>Use</FullTextSearch>
				</Properties>
			</Dimension>
"@
            return @"
$hdr
	<Sequence uuid="$($g[6])">
		<InternalInfo>
$t0$t1$t2
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<MoveBoundaryOnPosting>DontMove</MoveBoundaryOnPosting>
			<Documents/>
			<RegisterRecords/>
			<DataLockControlMode>Managed</DataLockControlMode>
		</Properties>
		<ChildObjects>
$dim
		</ChildObjects>
	</Sequence>
</MetaDataObject>
"@
        }
        'DocumentJournal' {
            $t0 = Get-GeneratedTypePair "DocumentJournalSelection.$e" 'Selection' $g[0] $g[1]
            $t1 = Get-GeneratedTypePair "DocumentJournalList.$e" 'List' $g[2] $g[3]
            $t2 = Get-GeneratedTypePair "DocumentJournalManager.$e" 'Manager' $g[4] $g[5]
            $std = (Get-XrStandardAttributeCommon 'Type'), (Get-XrStandardAttributeCommon 'Ref'), (Get-XrStandardAttributeCommon 'Date'), (Get-XrStandardAttributeCommon 'Posted'), (Get-XrStandardAttributeCommon 'DeletionMark'), (Get-XrStandardAttributeCommon 'Number') -join "`n"
            return @"
$hdr
	<DocumentJournal uuid="$($g[6])">
		<InternalInfo>
$t0$t1$t2
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<DefaultForm/>
			<AuxiliaryForm/>
			<UseStandardCommands>false</UseStandardCommands>
			<RegisteredDocuments/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<StandardAttributes>
$std
			</StandardAttributes>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects/>
	</DocumentJournal>
</MetaDataObject>
"@
        }
        'BusinessProcess' {
            $pairs = @(
                @('BusinessProcessObject', 'Object'),
                @('BusinessProcessRef', 'Ref'),
                @('BusinessProcessSelection', 'Selection'),
                @('BusinessProcessList', 'List'),
                @('BusinessProcessManager', 'Manager'),
                @('BusinessProcessRoutePointRef', 'RoutePointRef')
            )
            $ii = ''
            $ix = 0
            foreach ($p in $pairs) {
                $ii += Get-GeneratedTypePair "$($p[0]).$e" $p[1] $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $std = (Get-XrStandardAttributeCommon 'Started'), (Get-XrStandardAttributeCommon 'HeadTask'), (Get-XrStandardAttributeCommon 'Completed'), (Get-XrStandardAttributeCommon 'Ref'), (Get-XrStandardAttributeCommon 'DeletionMark'), (Get-XrStandardAttributeCommon 'Date' 'ShowError'), (Get-XrStandardAttributeCommon 'Number') -join "`n"
            return @"
$hdr
	<BusinessProcess uuid="$($g[12])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<EditType>InDialog</EditType>
			<InputByString/>
			<CreateOnInput>DontUse</CreateOnInput>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<DefaultObjectForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<NumberType>String</NumberType>
			<NumberLength>11</NumberLength>
			<NumberAllowedLength>Variable</NumberAllowedLength>
			<CheckUnique>false</CheckUnique>
			<StandardAttributes>
$std
			</StandardAttributes>
			<Characteristics/>
			<Autonumbering>false</Autonumbering>
			<BasedOn/>
			<NumberPeriodicity>Nonperiodical</NumberPeriodicity>
			<Task/>
			<CreateTaskInPrivilegedMode>false</CreateTaskInPrivilegedMode>
			<DataLockFields/>
			<DataLockControlMode>Managed</DataLockControlMode>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<FullTextSearch>DontUse</FullTextSearch>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
		<ChildObjects/>
	</BusinessProcess>
</MetaDataObject>
"@
        }
        'Task' {
            $pairs = @(
                @('TaskObject', 'Object'),
                @('TaskRef', 'Ref'),
                @('TaskSelection', 'Selection'),
                @('TaskList', 'List'),
                @('TaskManager', 'Manager')
            )
            $ii = ''
            $ix = 0
            foreach ($p in $pairs) {
                $ii += Get-GeneratedTypePair "$($p[0]).$e" $p[1] $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $std = (Get-XrStandardAttributeCommon 'Executed'), (Get-XrStandardAttributeCommon 'Description' 'ShowError'), (Get-XrStandardAttributeCommon 'RoutePoint'), (Get-XrStandardAttributeCommon 'BusinessProcess'), (Get-XrStandardAttributeCommon 'Ref'), (Get-XrStandardAttributeCommon 'DeletionMark'), (Get-XrStandardAttributeCommon 'Date' 'ShowError'), (Get-XrStandardAttributeCommon 'Number') -join "`n"
            return @"
$hdr
	<Task uuid="$($g[10])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<NumberType>String</NumberType>
			<NumberLength>11</NumberLength>
			<NumberAllowedLength>Variable</NumberAllowedLength>
			<CheckUnique>false</CheckUnique>
			<Autonumbering>false</Autonumbering>
			<TaskNumberAutoPrefix>BusinessProcessNumber</TaskNumberAutoPrefix>
			<DescriptionLength>150</DescriptionLength>
			<Addressing/>
			<MainAddressingAttribute/>
			<CurrentPerformer/>
			<BasedOn/>
			<StandardAttributes>
$std
			</StandardAttributes>
			<Characteristics/>
			<DefaultPresentation>AsDescription</DefaultPresentation>
			<EditType>InDialog</EditType>
			<InputByString/>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<CreateOnInput>DontUse</CreateOnInput>
			<DefaultObjectForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<DataLockFields/>
			<DataLockControlMode>Managed</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
		<ChildObjects/>
	</Task>
</MetaDataObject>
"@
        }
        'ExchangePlan' {
            $thisNode = $g[0]
            $pairs = @(
                @('ExchangePlanObject', 'Object'),
                @('ExchangePlanRef', 'Ref'),
                @('ExchangePlanSelection', 'Selection'),
                @('ExchangePlanList', 'List'),
                @('ExchangePlanManager', 'Manager')
            )
            $ii = "			<xr:ThisNode>$thisNode</xr:ThisNode>`n"
            $ix = 1
            foreach ($p in $pairs) {
                $ii += Get-GeneratedTypePair "$($p[0]).$e" $p[1] $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $stdNames = @(
                @('ExchangeDate', 'DontCheck'),
                @('ThisNode', 'DontCheck'),
                @('ReceivedNo', 'DontCheck'),
                @('SentNo', 'DontCheck'),
                @('Ref', 'DontCheck'),
                @('DeletionMark', 'DontCheck'),
                @('Description', 'ShowError'),
                @('Code', 'ShowError')
            )
            $std = ($stdNames | ForEach-Object { Get-XrStandardAttributeCommon $_[0] $_[1] }) -join "`n"
            return @"
$hdr
	<ExchangePlan uuid="$($g[11])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<CodeLength>9</CodeLength>
			<CodeAllowedLength>Variable</CodeAllowedLength>
			<DescriptionLength>150</DescriptionLength>
			<DefaultPresentation>AsDescription</DefaultPresentation>
			<EditType>InDialog</EditType>
			<QuickChoice>false</QuickChoice>
			<ChoiceMode>BothWays</ChoiceMode>
			<InputByString/>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<DefaultObjectForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<StandardAttributes>
$std
			</StandardAttributes>
			<Characteristics/>
			<BasedOn/>
			<DistributedInfoBase>false</DistributedInfoBase>
			<IncludeConfigurationExtensions>false</IncludeConfigurationExtensions>
			<CreateOnInput>DontUse</CreateOnInput>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<DataLockFields/>
			<DataLockControlMode>Managed</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
		<ChildObjects/>
	</ExchangePlan>
</MetaDataObject>
"@
        }
        'InformationRegister' {
            $irPeriodicity = 'Nonperiodical'
            $irWriteMode = 'Independent'
            if (-not [string]::IsNullOrWhiteSpace($ReferenceConfigurationRoot)) {
                $refIr = [System.IO.Path]::Combine([System.IO.Path]::GetFullPath($ReferenceConfigurationRoot), 'InformationRegisters', "$ObjName.xml")
                if (Test-Path -LiteralPath $refIr) {
                    try {
                        $rawIr = [System.IO.File]::ReadAllText($refIr, [System.Text.UTF8Encoding]::new($false))
                        $mPer = [regex]::Match($rawIr, '<InformationRegisterPeriodicity>\s*([^<]+?)\s*</InformationRegisterPeriodicity>')
                        if ($mPer.Success) {
                            $irPeriodicity = $mPer.Groups[1].Value.Trim()
                        }
                    }
                    catch {
                    }
                }
            }
            $refChildren = Get-ReferenceRegisterChildObjectsXml -MdTag 'InformationRegister' -ObjName $ObjName -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot
            if (-not [string]::IsNullOrWhiteSpace($refChildren)) {
                $fmtIR = if ($script:DumpFormatVersion) { [string]$script:DumpFormatVersion } else { Get-ConfigDumpDefaultDumpFormatVersion }
                $stdIR = (Get-XrStandardAttributeCommon 'Active'), (Get-XrStandardAttributeCommon 'LineNumber'), (Get-XrStandardAttributeCommon 'Recorder'), (Get-XrStandardAttributeCommon 'Period' 'ShowError') -join "`n"
                return @"
$hdr
	<InformationRegister uuid="$($g[14])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<EditType>InDialog</EditType>
			<DefaultRecordForm/>
			<DefaultListForm/>
			<AuxiliaryRecordForm/>
			<AuxiliaryListForm/>
			<StandardAttributes>
$stdIR
			</StandardAttributes>
			<InformationRegisterPeriodicity>$irPeriodicity</InformationRegisterPeriodicity>
			<WriteMode>$irWriteMode</WriteMode>
			<MainFilterOnPeriod>false</MainFilterOnPeriod>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<DataLockControlMode>Managed</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<EnableTotalsSliceFirst>false</EnableTotalsSliceFirst>
			<EnableTotalsSliceLast>false</EnableTotalsSliceLast>
			<RecordPresentation/>
			<ExtendedRecordPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
		<ChildObjects>
$refChildren
		</ChildObjects>
	</InformationRegister>
</MetaDataObject>
"@
            }
            $cats = @('Record', 'Manager', 'Selection', 'List', 'RecordSet', 'RecordKey', 'RecordManager')
            $ii = ''
            $ix = 0
            foreach ($c in $cats) {
                $ii += Get-GeneratedTypePair "InformationRegister$c.$e" $c $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $std = (Get-XrStandardAttributeCommon 'Active'), (Get-XrStandardAttributeCommon 'LineNumber'), (Get-XrStandardAttributeCommon 'Recorder'), (Get-XrStandardAttributeCommon 'Period' 'ShowError') -join "`n"
            $res = @"
			<Resource uuid="$($g[20])">
				<Properties>
					<Name>Значение</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Значение</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:decimal</v8:Type>
						<v8:NumberQualifiers>
							<v8:Digits>15</v8:Digits>
							<v8:FractionDigits>2</v8:FractionDigits>
							<v8:AllowedSign>Any</v8:AllowedSign>
						</v8:NumberQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillFromFillingValue>false</FillFromFillingValue>
					<FillValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<Indexing>DontIndex</Indexing>
					<FullTextSearch>Use</FullTextSearch>
					<DataHistory>Use</DataHistory>
				</Properties>
			</Resource>
"@
            $fmtIR = if ($script:DumpFormatVersion) { [string]$script:DumpFormatVersion } else { Get-ConfigDumpDefaultDumpFormatVersion }
            $trmDim = ''
            if (Test-ConfigDumpFormatAllowsProperty -DumpFormatVersion $fmtIR -PropertyName 'TypeReductionMode') {
                $trmDim = "`r`n`t`t`t`t`t<TypeReductionMode>TransformValues</TypeReductionMode>"
            }
            $dim = @"
			<Dimension uuid="$($g[21])">
				<Properties>
					<Name>Ключ</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Ключ</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:string</v8:Type>
						<v8:StringQualifiers>
							<v8:Length>100</v8:Length>
							<v8:AllowedLength>Variable</v8:AllowedLength>
						</v8:StringQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillFromFillingValue>false</FillFromFillingValue>
					<FillValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<Master>true</Master>
					<MainFilter>true</MainFilter>
					<DenyIncompleteValues>false</DenyIncompleteValues>
					<Indexing>DontIndex</Indexing>
					<FullTextSearch>Use</FullTextSearch>
					<DataHistory>Use</DataHistory>$trmDim
				</Properties>
			</Dimension>
"@
            return @"
$hdr
	<InformationRegister uuid="$($g[14])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<EditType>InDialog</EditType>
			<DefaultRecordForm/>
			<DefaultListForm/>
			<AuxiliaryRecordForm/>
			<AuxiliaryListForm/>
			<StandardAttributes>
$std
			</StandardAttributes>
			<InformationRegisterPeriodicity>$irPeriodicity</InformationRegisterPeriodicity>
			<WriteMode>$irWriteMode</WriteMode>
			<MainFilterOnPeriod>false</MainFilterOnPeriod>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<DataLockControlMode>Managed</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<EnableTotalsSliceFirst>false</EnableTotalsSliceFirst>
			<EnableTotalsSliceLast>false</EnableTotalsSliceLast>
			<RecordPresentation/>
			<ExtendedRecordPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
		<ChildObjects>
$res
$dim
		</ChildObjects>
	</InformationRegister>
</MetaDataObject>
"@
        }
        'AccumulationRegister' {
            $refChildren = Get-ReferenceRegisterChildObjectsXml -MdTag 'AccumulationRegister' -ObjName $ObjName -ReferenceConfigurationRoot $ReferenceConfigurationRoot -MainConfigurationReferenceRoot $MainConfigurationReferenceRoot
            if (-not [string]::IsNullOrWhiteSpace($refChildren)) {
                $catsAcc = @('Record', 'Manager', 'Selection', 'List', 'RecordSet', 'RecordKey')
                $iiAcc = ''
                $ixAcc = 0
                foreach ($c in $catsAcc) {
                    $iiAcc += Get-GeneratedTypePair "AccumulationRegister$c.$e" $c $g[$ixAcc] $g[$ixAcc + 1]
                    $ixAcc += 2
                }
                $stdAcc = (Get-XrStandardAttributeCommon 'RecordType'), (Get-XrStandardAttributeCommon 'Active'), (Get-XrStandardAttributeCommon 'LineNumber'), (Get-XrStandardAttributeCommon 'Recorder'), (Get-XrStandardAttributeCommon 'Period' 'ShowError') -join "`n"
                return @"
$hdr
	<AccumulationRegister uuid="$($g[12])">
		<InternalInfo>
$iiAcc
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<DefaultListForm/>
			<AuxiliaryListForm/>
			<RegisterType>Balance</RegisterType>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<StandardAttributes>
$stdAcc
			</StandardAttributes>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<EnableTotalsSplitting>false</EnableTotalsSplitting>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects>
$refChildren
		</ChildObjects>
	</AccumulationRegister>
</MetaDataObject>
"@
            }
            $cats = @('Record', 'Manager', 'Selection', 'List', 'RecordSet', 'RecordKey')
            $ii = ''
            $ix = 0
            foreach ($c in $cats) {
                $ii += Get-GeneratedTypePair "AccumulationRegister$c.$e" $c $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $std = (Get-XrStandardAttributeCommon 'RecordType'), (Get-XrStandardAttributeCommon 'Active'), (Get-XrStandardAttributeCommon 'LineNumber'), (Get-XrStandardAttributeCommon 'Recorder'), (Get-XrStandardAttributeCommon 'Period' 'ShowError') -join "`n"
            $res = @"
			<Resource uuid="$($g[20])">
				<Properties>
					<Name>Сумма</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Сумма</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:decimal</v8:Type>
						<v8:NumberQualifiers>
							<v8:Digits>15</v8:Digits>
							<v8:FractionDigits>2</v8:FractionDigits>
							<v8:AllowedSign>Any</v8:AllowedSign>
						</v8:NumberQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<FullTextSearch>Use</FullTextSearch>
				</Properties>
			</Resource>
"@
            $dim = @"
			<Dimension uuid="$($g[21])">
				<Properties>
					<Name>Измерение</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Измерение</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:string</v8:Type>
						<v8:StringQualifiers>
							<v8:Length>100</v8:Length>
							<v8:AllowedLength>Variable</v8:AllowedLength>
						</v8:StringQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<Indexing>DontIndex</Indexing>
					<FullTextSearch>Use</FullTextSearch>
				</Properties>
			</Dimension>
"@
            return @"
$hdr
	<AccumulationRegister uuid="$($g[12])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<DefaultListForm/>
			<AuxiliaryListForm/>
			<RegisterType>Balance</RegisterType>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<StandardAttributes>
$std
			</StandardAttributes>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<EnableTotalsSplitting>false</EnableTotalsSplitting>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects>
$res
$dim
		</ChildObjects>
	</AccumulationRegister>
</MetaDataObject>
"@
        }
        'AccountingRegister' {
            $cats = @('Record', 'ExtDimensions', 'RecordSet', 'RecordKey', 'Selection', 'List', 'Manager')
            $ii = ''
            $ix = 0
            foreach ($c in $cats) {
                $ii += Get-GeneratedTypePair "AccountingRegister$c.$e" $c $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            # Без Correspondence / MaxExtDimensionCount>0 платформа не принимает ExtDimension* и BalanceGroupNames.
            $stdParts = @('PeriodAdjustment', 'Account', 'Active', 'LineNumber', 'Recorder')
            $std = (($stdParts | ForEach-Object { Get-XrStandardAttributeCommon $_ }) + (Get-XrStandardAttributeCommon 'Period' 'ShowError')) -join "`n"
            $res = @"
			<Resource uuid="$($g[20])">
				<Properties>
					<Name>Сумма</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Сумма</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:decimal</v8:Type>
						<v8:NumberQualifiers>
							<v8:Digits>15</v8:Digits>
							<v8:FractionDigits>2</v8:FractionDigits>
							<v8:AllowedSign>Any</v8:AllowedSign>
						</v8:NumberQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<Balance>true</Balance>
					<FullTextSearch>Use</FullTextSearch>
				</Properties>
			</Resource>
"@
            $dim = @"
			<Dimension uuid="$($g[21])">
				<Properties>
					<Name>Измерение</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Измерение</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:string</v8:Type>
						<v8:StringQualifiers>
							<v8:Length>100</v8:Length>
							<v8:AllowedLength>Variable</v8:AllowedLength>
						</v8:StringQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<Balance>true</Balance>
					<Indexing>DontIndex</Indexing>
					<FullTextSearch>Use</FullTextSearch>
				</Properties>
			</Dimension>
"@
            return @"
$hdr
	<AccountingRegister uuid="$($g[14])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<ChartOfAccounts/>
			<Correspondence>false</Correspondence>
			<PeriodAdjustmentLength>0</PeriodAdjustmentLength>
			<DefaultListForm/>
			<AuxiliaryListForm/>
			<StandardAttributes>
$std
			</StandardAttributes>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<EnableTotalsSplitting>false</EnableTotalsSplitting>
			<FullTextSearch>DontUse</FullTextSearch>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects>
$res
$dim
		</ChildObjects>
	</AccountingRegister>
</MetaDataObject>
"@
        }
        'CalculationRegister' {
            $cats = @('Record', 'Manager', 'Selection', 'List', 'RecordSet', 'RecordKey', 'Recalcs')
            $ii = ''
            $ix = 0
            foreach ($c in $cats) {
                $pref = if ($c -eq 'Recalcs') { 'RecalculationsManager' } else { "CalculationRegister$c" }
                $ii += Get-GeneratedTypePair "$pref.$e" $c $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $stdList = @(
                @('RegistrationPeriod', 'ShowError'),
                @('ReversingEntry', 'DontCheck'),
                @('Active', 'DontCheck'),
                @('EndOfBasePeriod', 'DontCheck'),
                @('BegOfBasePeriod', 'DontCheck'),
                @('EndOfActionPeriod', 'ShowError'),
                @('BegOfActionPeriod', 'ShowError'),
                @('ActionPeriod', 'DontCheck'),
                @('CalculationType', 'ShowError'),
                @('LineNumber', 'DontCheck'),
                @('Recorder', 'DontCheck')
            )
            $std = ($stdList | ForEach-Object { Get-XrStandardAttributeCommon $_[0] $_[1] }) -join "`n"
            $res = @"
			<Resource uuid="$($g[20])">
				<Properties>
					<Name>Результат</Name>
					<Synonym>
						<v8:item>
							<v8:lang>ru</v8:lang>
							<v8:content>Результат</v8:content>
						</v8:item>
					</Synonym>
					<Comment/>
					<Type>
						<v8:Type>xs:decimal</v8:Type>
						<v8:NumberQualifiers>
							<v8:Digits>15</v8:Digits>
							<v8:FractionDigits>2</v8:FractionDigits>
							<v8:AllowedSign>Any</v8:AllowedSign>
						</v8:NumberQualifiers>
					</Type>
					<PasswordMode>false</PasswordMode>
					<Format/>
					<EditFormat/>
					<ToolTip/>
					<MarkNegatives>false</MarkNegatives>
					<Mask/>
					<MultiLine>false</MultiLine>
					<ExtendedEdit>false</ExtendedEdit>
					<MinValue xsi:nil="true"/>
					<MaxValue xsi:nil="true"/>
					<FillChecking>DontCheck</FillChecking>
					<ChoiceFoldersAndItems>Items</ChoiceFoldersAndItems>
					<ChoiceParameterLinks/>
					<ChoiceParameters/>
					<QuickChoice>Auto</QuickChoice>
					<CreateOnInput>Auto</CreateOnInput>
					<ChoiceForm/>
					<LinkByType/>
					<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
					<FullTextSearch>Use</FullTextSearch>
				</Properties>
			</Resource>
"@
            return @"
$hdr
	<CalculationRegister uuid="$($g[14])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<DefaultListForm/>
			<AuxiliaryListForm/>
			<Periodicity>Month</Periodicity>
			<ActionPeriod>false</ActionPeriod>
			<BasePeriod>false</BasePeriod>
			<Schedule/>
			<ScheduleValue/>
			<ScheduleDate/>
			<ChartOfCalculationTypes/>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<StandardAttributes>
$std
			</StandardAttributes>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects>
$res
		</ChildObjects>
	</CalculationRegister>
</MetaDataObject>
"@
        }
        'ChartOfCharacteristicTypes' {
            $cats = @('Object', 'Ref', 'Selection', 'List', 'Characteristic', 'Manager')
            $ii = ''
            $ix = 0
            foreach ($c in $cats) {
                $pref = if ($c -eq 'Object') { 'ChartOfCharacteristicTypesObject' } elseif ($c -eq 'Characteristic') { 'Characteristic' } else { "ChartOfCharacteristicTypes$c" }
                $ii += Get-GeneratedTypePair "$pref.$e" $c $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $stdNames = @('PredefinedDataName', 'ValueType', 'Description', 'Code', 'IsFolder', 'Parent', 'Predefined', 'DeletionMark', 'Ref')
            $std = ($stdNames | ForEach-Object {
                    $fc = if ($_ -eq 'Description') { 'ShowError' } else { 'DontCheck' }
                    Get-XrStandardAttributeCommon $_ $fc
                }) -join "`n"
            return @"
$hdr
	<ChartOfCharacteristicTypes uuid="$($g[12])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<CharacteristicExtValues/>
			<Type>
				<v8:Type>xs:string</v8:Type>
				<v8:StringQualifiers>
					<v8:Length>150</v8:Length>
					<v8:AllowedLength>Variable</v8:AllowedLength>
				</v8:StringQualifiers>
			</Type>
			<Hierarchical>false</Hierarchical>
			<FoldersOnTop>true</FoldersOnTop>
			<CodeLength>9</CodeLength>
			<CodeAllowedLength>Variable</CodeAllowedLength>
			<DescriptionLength>150</DescriptionLength>
			<CodeSeries>WholeCharacteristicKind</CodeSeries>
			<CheckUnique>false</CheckUnique>
			<Autonumbering>false</Autonumbering>
			<DefaultPresentation>AsDescription</DefaultPresentation>
			<StandardAttributes>
$std
			</StandardAttributes>
			<Characteristics/>
			<PredefinedDataUpdate>Auto</PredefinedDataUpdate>
			<EditType>InList</EditType>
			<QuickChoice>false</QuickChoice>
			<ChoiceMode>BothWays</ChoiceMode>
			<InputByString/>
			<CreateOnInput>DontUse</CreateOnInput>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<DefaultObjectForm/>
			<DefaultFolderForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<DefaultFolderChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryFolderForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<AuxiliaryFolderChoiceForm/>
			<BasedOn/>
			<DataLockFields/>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
		<ChildObjects/>
	</ChartOfCharacteristicTypes>
</MetaDataObject>
"@
        }
        'ChartOfAccounts' {
            $pairs = @(
                @('ChartOfAccountsObject', 'Object'),
                @('ChartOfAccountsRef', 'Ref'),
                @('ChartOfAccountsSelection', 'Selection'),
                @('ChartOfAccountsList', 'List'),
                @('ChartOfAccountsManager', 'Manager'),
                @('ChartOfAccountsExtDimensionTypes', 'ExtDimensionTypes'),
                @('ChartOfAccountsExtDimensionTypesRow', 'ExtDimensionTypesRow')
            )
            $ii = ''
            $ix = 0
            foreach ($p in $pairs) {
                $ii += Get-GeneratedTypePair "$($p[0]).$e" $p[1] $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $stdNames = @('PredefinedDataName', 'Order', 'OffBalance', 'Type', 'Description', 'Code', 'Parent', 'Predefined', 'DeletionMark', 'Ref')
            $std = ($stdNames | ForEach-Object {
                    $fc = if ($_ -in @('Description', 'Code')) { 'ShowError' } else { 'DontCheck' }
                    Get-XrStandardAttributeCommon $_ $fc
                }) -join "`n"
            return @"
$hdr
	<ChartOfAccounts uuid="$($g[14])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<IncludeHelpInContents>false</IncludeHelpInContents>
			<BasedOn/>
			<ExtDimensionTypes/>
			<MaxExtDimensionCount>0</MaxExtDimensionCount>
			<CodeMask/>
			<CodeLength>8</CodeLength>
			<DescriptionLength>150</DescriptionLength>
			<CodeSeries>WholeChartOfAccounts</CodeSeries>
			<CheckUnique>false</CheckUnique>
			<DefaultPresentation>AsCode</DefaultPresentation>
			<StandardAttributes>
$std
			</StandardAttributes>
			<Characteristics/>
			<StandardTabularSections/>
			<PredefinedDataUpdate>Auto</PredefinedDataUpdate>
			<EditType>InDialog</EditType>
			<QuickChoice>false</QuickChoice>
			<ChoiceMode>BothWays</ChoiceMode>
			<InputByString/>
			<CreateOnInput>DontUse</CreateOnInput>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<DefaultObjectForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<AutoOrderByCode>true</AutoOrderByCode>
			<OrderLength>8</OrderLength>
			<DataLockFields/>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
		</Properties>
		<ChildObjects/>
	</ChartOfAccounts>
</MetaDataObject>
"@
        }
        'ChartOfCalculationTypes' {
            $catMap = @(
                @('ChartOfCalculationTypesObject', 'Object'),
                @('ChartOfCalculationTypesRef', 'Ref'),
                @('ChartOfCalculationTypesSelection', 'Selection'),
                @('ChartOfCalculationTypesList', 'List'),
                @('ChartOfCalculationTypesManager', 'Manager'),
                @('DisplacingCalculationTypes', 'DisplacingCalculationTypes'),
                @('DisplacingCalculationTypesRow', 'DisplacingCalculationTypesRow'),
                @('BaseCalculationTypes', 'BaseCalculationTypes'),
                @('BaseCalculationTypesRow', 'BaseCalculationTypesRow'),
                @('LeadingCalculationTypes', 'LeadingCalculationTypes'),
                @('LeadingCalculationTypesRow', 'LeadingCalculationTypesRow')
            )
            $ii = ''
            $ix = 0
            foreach ($m in $catMap) {
                $ii += Get-GeneratedTypePair "$($m[0]).$e" $m[1] $g[$ix] $g[$ix + 1]
                $ix += 2
            }
            $stdNames = @('PredefinedDataName', 'Predefined', 'Ref', 'DeletionMark', 'ActionPeriodIsBasic', 'Description', 'Code')
            $std = ($stdNames | ForEach-Object {
                    $fc = if ($_ -eq 'Description') { 'ShowError' } else { 'DontCheck' }
                    Get-XrStandardAttributeCommon $_ $fc
                }) -join "`n"
            return @"
$hdr
	<ChartOfCalculationTypes uuid="$($g[22])">
		<InternalInfo>
$ii
		</InternalInfo>
		<Properties>
			<Name>$e</Name>
$syn
			<Comment/>
			<UseStandardCommands>false</UseStandardCommands>
			<CodeLength>9</CodeLength>
			<DescriptionLength>150</DescriptionLength>
			<CodeType>String</CodeType>
			<CodeAllowedLength>Variable</CodeAllowedLength>
			<DefaultPresentation>AsDescription</DefaultPresentation>
			<EditType>InDialog</EditType>
			<QuickChoice>false</QuickChoice>
			<ChoiceMode>BothWays</ChoiceMode>
			<InputByString/>
			<SearchStringModeOnInputByString>Begin</SearchStringModeOnInputByString>
			<FullTextSearchOnInputByString>DontUse</FullTextSearchOnInputByString>
			<ChoiceDataGetModeOnInputByString>Directly</ChoiceDataGetModeOnInputByString>
			<CreateOnInput>DontUse</CreateOnInput>
			<ChoiceHistoryOnInput>Auto</ChoiceHistoryOnInput>
			<DefaultObjectForm/>
			<DefaultListForm/>
			<DefaultChoiceForm/>
			<AuxiliaryObjectForm/>
			<AuxiliaryListForm/>
			<AuxiliaryChoiceForm/>
			<BasedOn/>
			<DependenceOnCalculationTypes>OnActionPeriod</DependenceOnCalculationTypes>
			<BaseCalculationTypes/>
			<ActionPeriodUse>false</ActionPeriodUse>
			<StandardAttributes>
$std
			</StandardAttributes>
			<Characteristics/>
			<StandardTabularSections/>
			<PredefinedDataUpdate>Auto</PredefinedDataUpdate>
			<DataLockFields/>
			<DataLockControlMode>Automatic</DataLockControlMode>
			<FullTextSearch>DontUse</FullTextSearch>
			<ObjectPresentation/>
			<ExtendedObjectPresentation/>
			<ListPresentation/>
			<ExtendedListPresentation/>
			<Explanation/>
			<DataHistory>DontUse</DataHistory>
			<UpdateDataHistoryImmediatelyAfterWrite>false</UpdateDataHistoryImmediatelyAfterWrite>
			<ExecuteAfterWriteDataHistoryVersionProcessing>false</ExecuteAfterWriteDataHistoryVersionProcessing>
		</Properties>
		<ChildObjects/>
	</ChartOfCalculationTypes>
</MetaDataObject>
"@
        }
    }

    return $null
}
