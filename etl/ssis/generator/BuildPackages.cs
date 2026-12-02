// Holding Pattern - SSIS package generator.
//
// Builds every .dtsx package of the ETL with the official SSIS object model
// (Microsoft.SqlServer.ManagedDTS + DTSPipelineWrap), validates them and saves them
// next to the VS project. Packages produced this way open natively in Visual Studio
// (SSIS extension) and run with dtexec / SQL Server Agent.
//
// Compiled with the .NET Framework C# compiler (C# 5) by scripts\build_ssis.ps1.
// Usage: BuildPackages.exe <repoRoot> <outDir> <year> <hubList> <pythonExe> <server>

using System;
using System.Collections.Generic;
using System.IO;
using Microsoft.SqlServer.Dts.Runtime;
using Microsoft.SqlServer.Dts.Pipeline.Wrapper;
using Microsoft.SqlServer.Dts.Tasks.ExecuteSQLTask;
using RW = Microsoft.SqlServer.Dts.Runtime.Wrapper;

namespace HoldingPattern.Ssis
{
    public class Col
    {
        public string Name; public int Width;
        public Col(string name, int width) { Name = name; Width = width; }
    }

    // Collects validation errors so the generator fails loudly.
    public class Events : DefaultEvents
    {
        public List<string> Errors = new List<string>();
        public override bool OnError(DtsObject source, int errorCode, string subComponent, string description,
                                     string helpFile, int helpContext, string idofInterfaceWithError)
        {
            Errors.Add(subComponent + ": " + description);
            return false;
        }
    }

    public static class Program
    {
        static readonly Application App = new Application();
        static string RepoRoot, OutDir, HubList, PythonExe, Server;
        static int Year;

        // ------------------------------------------------------------ source layouts
        static Col[] BtsCols = {
            new Col("Year",4), new Col("Month",2), new Col("DayofMonth",2), new Col("DayOfWeek",1),
            new Col("FlightDate",10), new Col("Reporting_Airline",3), new Col("Tail_Number",10),
            new Col("Flight_Number_Reporting_Airline",6), new Col("Origin",5), new Col("OriginCityName",120),
            new Col("OriginState",2), new Col("Dest",5), new Col("DestCityName",120), new Col("DestState",2),
            new Col("CRSDepTime",4), new Col("DepTime",4), new Col("DepDelay",16), new Col("DepDelayMinutes",16),
            new Col("DepDel15",16), new Col("TaxiOut",16), new Col("WheelsOff",4), new Col("WheelsOn",4),
            new Col("TaxiIn",16), new Col("CRSArrTime",4), new Col("ArrTime",4), new Col("ArrDelay",16),
            new Col("ArrDelayMinutes",16), new Col("ArrDel15",16), new Col("Cancelled",16),
            new Col("CancellationCode",1), new Col("Diverted",16), new Col("CRSElapsedTime",16),
            new Col("ActualElapsedTime",16), new Col("AirTime",16), new Col("Distance",16),
            new Col("CarrierDelay",16), new Col("WeatherDelay",16), new Col("NASDelay",16),
            new Col("SecurityDelay",16), new Col("LateAircraftDelay",16) };
        static Col[] MetarCols = {
            new Col("station",5), new Col("valid",20), new Col("tmpf",16), new Col("dwpf",16), new Col("relh",16),
            new Col("drct",16), new Col("sknt",16), new Col("gust",16), new Col("p01i",16), new Col("alti",16),
            new Col("vsby",16), new Col("skyc1",5), new Col("skyc2",5), new Col("skyc3",5), new Col("skyc4",5),
            new Col("skyl1",16), new Col("skyl2",16), new Col("skyl3",16), new Col("skyl4",16), new Col("wxcodes",100) };
        static Col[] AirportCols = {
            new Col("airport_id",10), new Col("name",200), new Col("city",200), new Col("country",100),
            new Col("iata",10), new Col("icao",10), new Col("latitude",30), new Col("longitude",30),
            new Col("altitude",20), new Col("timezone_offset",10), new Col("dst",5), new Col("tz_name",60),
            new Col("type",30), new Col("source",30) };
        static Col[] AirlineCols = {
            new Col("airline_id",10), new Col("name",200), new Col("alias",200), new Col("iata",10),
            new Col("icao",10), new Col("callsign",100), new Col("country",100), new Col("active",5) };
        static Col[] FaaMasterCols = {
            new Col("n_number",10), new Col("serial_number",40), new Col("mfr_mdl_code",10), new Col("year_mfr",10),
            new Col("type_aircraft",5), new Col("type_engine",5), new Col("status_code",5), new Col("registrant_name",200) };
        static Col[] FaaRefCols = {
            new Col("code",10), new Col("mfr",60), new Col("model",60), new Col("type_acft",5),
            new Col("type_eng",5), new Col("no_eng",10), new Col("no_seats",10) };

        public static int Main(string[] args)
        {
            if (args.Length < 6) { Console.Error.WriteLine("Usage: BuildPackages <repoRoot> <outDir> <year> <hubList> <pythonExe> <server>"); return 2; }
            RepoRoot = args[0].TrimEnd('\\'); OutDir = args[1]; Year = int.Parse(args[2]);
            HubList = args[3]; PythonExe = args[4]; Server = args[5];
            Directory.CreateDirectory(OutDir);
            int failures = 0;
            failures += Save(BuildFlightIngestion(), "01_Flight_Ingestion");
            failures += Save(BuildWeather(), "02_Weather_Ingestion");
            failures += Save(BuildReference(), "03_Reference_Dimensions");
            failures += Save(BuildFactLoad(), "04_Fact_Load");
            failures += Save(BuildAggregationMl(), "05_Aggregation_ML");
            failures += Save(BuildMaster(), "00_Master");
            Console.WriteLine(failures == 0 ? "All packages generated and validated." : failures + " package(s) with validation errors.");
            return failures == 0 ? 0 : 1;
        }

        static int Save(Package p, string name)
        {
            string path = Path.Combine(OutDir, name + ".dtsx");
            Events ev = new Events();
            DTSExecResult r = p.Validate(null, null, ev, null);
            App.SaveToXml(path, p, null);
            Console.WriteLine("{0,-28} validation: {1}", name, r);
            foreach (string e in ev.Errors) Console.WriteLine("    ERROR " + e);
            return r == DTSExecResult.Success ? 0 : 1;
        }

        // =================================================================== helpers
        static Package NewPackage(string name, string description)
        {
            Package p = new Package();
            p.Name = name;
            p.Description = description;
            p.ProtectionLevel = DTSProtectionLevel.DontSaveSensitive;
            p.Variables.Add("RepoRoot", false, "User", RepoRoot);
            p.Variables.Add("Year", false, "User", Year);
            p.Variables.Add("HubList", false, "User", HubList);
            p.Variables.Add("ForceReload", false, "User", 0);
            p.Variables.Add("RunML", false, "User", 1);
            p.Variables.Add("MasterAuditId", false, "User", 0);
            p.Variables.Add("AuditId", false, "User", 0);
            return p;
        }

        // Children receive the master's variables through Parent Package Variable configurations.
        static void AddParentConfigs(Package p)
        {
            p.EnableConfigurations = true;
            foreach (string v in new[] { "RepoRoot", "Year", "HubList", "ForceReload", "RunML", "MasterAuditId" })
            {
                Configuration c = p.Configurations.Add();
                c.Name = "Parent_" + v;
                c.ConfigurationType = DTSConfigurationType.ParentVariable;
                c.ConfigurationString = v;
                c.PackagePath = "\\Package.Variables[User::" + v + "].Properties[Value]";
            }
        }

        static Variable ExprVar(Package p, string name, object init, string expr)
        {
            Variable v = p.Variables.Add(name, false, "User", init);
            v.EvaluateAsExpression = true;
            v.Expression = expr;
            return v;
        }

        static ConnectionManager OleDb(Package p, string name, string db)
        {
            ConnectionManager cm = p.Connections.Add("OLEDB");
            cm.Name = name;
            cm.Description = "SQL Server database " + db;
            cm.ConnectionString = "Data Source=" + Server + ";Initial Catalog=" + db +
                ";Provider=MSOLEDBSQL19.1;Integrated Security=SSPI;Use Encryption for Data=Optional;" +
                "Auto Translate=False;Application Name=HoldingPattern-SSIS;";
            return cm;
        }

        static ConnectionManager FlatFile(Package p, string name, Col[] cols, string samplePath, string pathExpr)
        {
            ConnectionManager cm = p.Connections.Add("FLATFILE");
            cm.Name = name;
            cm.ConnectionString = samplePath;
            cm.Properties["Format"].SetValue(cm, "Delimited");
            cm.Properties["ColumnNamesInFirstDataRow"].SetValue(cm, true);
            cm.Properties["CodePage"].SetValue(cm, 65001);
            cm.Properties["Unicode"].SetValue(cm, false);
            cm.Properties["TextQualifier"].SetValue(cm, "\"");
            cm.Properties["HeaderRowDelimiter"].SetValue(cm, "\r\n");
            RW.IDTSConnectionManagerFlatFile100 ff = (RW.IDTSConnectionManagerFlatFile100)cm.InnerObject;
            for (int i = 0; i < cols.Length; i++)
            {
                RW.IDTSConnectionManagerFlatFileColumn100 c = ff.Columns.Add();
                c.ColumnType = "Delimited";
                c.ColumnDelimiter = i == cols.Length - 1 ? "\r\n" : ",";
                c.DataType = RW.DataType.DT_WSTR;
                c.MaximumWidth = cols[i].Width;
                c.TextQualified = true;
                ((RW.IDTSName100)c).Name = cols[i].Name;
            }
            if (pathExpr != null) cm.SetExpression("ConnectionString", pathExpr);
            return cm;
        }

        static TaskHost Sql(IDTSSequence parent, string name, ConnectionManager cm, string sqlExpression, params string[] resultVars)
        {
            TaskHost th = (TaskHost)parent.Executables.Add("STOCK:SQLTask");
            th.Name = name;
            ExecuteSQLTask t = (ExecuteSQLTask)th.InnerObject;
            t.Connection = cm.ID;
            t.SqlStatementSourceType = SqlStatementSourceType.DirectInput;
            t.SqlStatementSource = "SELECT 1";
            th.SetExpression("SqlStatementSource", sqlExpression);
            if (resultVars != null && resultVars.Length > 0)
            {
                t.ResultSetType = ResultSetType.ResultSetType_SingleRow;
                for (int i = 0; i < resultVars.Length; i++)
                {
                    IDTSResultBinding rb = t.ResultSetBindings.Add();
                    rb.ResultName = i.ToString();
                    rb.DtsVariableName = "User::" + resultVars[i];
                }
            }
            return th;
        }

        static TaskHost Process(IDTSSequence parent, string name, string arguments)
        {
            TaskHost th = (TaskHost)parent.Executables.Add("STOCK:ExecuteProcessTask");
            th.Name = name;
            th.Properties["Executable"].SetValue(th, PythonExe);
            th.Properties["Arguments"].SetValue(th, arguments);
            th.Properties["WorkingDirectory"].SetValue(th, RepoRoot);
            th.SetExpression("WorkingDirectory", "@[User::RepoRoot]");
            return th;
        }

        static PrecedenceConstraint Then(IDTSSequence parent, Executable from, Executable to, string expression)
        {
            PrecedenceConstraint pc = parent.PrecedenceConstraints.Add(from, to);
            pc.Value = DTSExecResult.Success;
            if (expression != null)
            {
                pc.EvalOp = DTSPrecedenceEvalOp.ExpressionAndConstraint;
                pc.Expression = expression;
            }
            return pc;
        }

        static ForEachLoop FileLoop(IDTSSequence parent, string name, string dirExpr, string specExpr, string fileVar)
        {
            ForEachLoop loop = (ForEachLoop)parent.Executables.Add("STOCK:FOREACHLOOP");
            loop.Name = name;
            ForEachEnumeratorInfo info = App.ForEachEnumeratorInfos["Foreach File Enumerator"];
            ForEachEnumeratorHost host = info.CreateNew();
            host.Properties["Directory"].SetValue(host, RepoRoot);
            host.Properties["FileSpec"].SetValue(host, "*.csv");
            string retrieval = host.Properties.Contains("FileNameRetrieval") ? "FileNameRetrieval" : "FileNameRetrievalType";
            host.Properties[retrieval].SetValue(host, 1);   // name and extension
            host.Properties["Recurse"].SetValue(host, false);
            host.SetExpression("Directory", dirExpr);
            host.SetExpression("FileSpec", specExpr);
            loop.ForEachEnumerator = host;
            ForEachVariableMapping vm = loop.VariableMappings.Add();
            vm.VariableName = "User::" + fileVar;
            vm.ValueIndex = 0;
            return loop;
        }

        // Marks the current audit row as FAILED when anything fails.
        static void AddOnErrorHandler(Package p, ConnectionManager dwh, string auditVar)
        {
            DtsEventHandler h = (DtsEventHandler)p.EventHandlers.Add("OnError");
            Sql(h, "SQL Mark audit FAILED", dwh,
                "\"UPDATE etl.etl_audit_log SET status = 'FAILED', end_time = SYSDATETIME(), message = LEFT(N'\" + " +
                "REPLACE(@[System::ErrorDescription], \"'\", \"''\") + \"', 2000) WHERE audit_id IN (\" + " +
                "(DT_WSTR,12)@[User::" + auditVar + "] + \") AND status = 'RUNNING'\"");
        }

        // ------------------------------------------------------- data flow helpers
        static MainPipe DataFlow(IDTSSequence parent, string name, out TaskHost th)
        {
            th = (TaskHost)parent.Executables.Add("STOCK:PipelineTask");
            th.Name = name;
            th.DelayValidation = true;
            MainPipe mp = (MainPipe)th.InnerObject;
            mp.DefaultBufferMaxRows = 20000;
            return mp;
        }

        static IDTSComponentMetaData100 Comp(MainPipe mp, string componentName, string name, out CManagedComponentWrapper inst)
        {
            IDTSComponentMetaData100 c = mp.ComponentMetaDataCollection.New();
            c.ComponentClassID = App.PipelineComponentInfos[componentName].CreationName;
            inst = c.Instantiate();
            inst.ProvideComponentProperties();
            // '.', '[', ']' are not allowed in SSIS object names
            c.Name = name.Replace(".", "_").Replace("[", "").Replace("]", "");
            return c;
        }

        static void UseConnection(IDTSComponentMetaData100 c, ConnectionManager cm)
        {
            c.RuntimeConnectionCollection[0].ConnectionManager = DtsConvert.GetExtendedInterface(cm);
            c.RuntimeConnectionCollection[0].ConnectionManagerID = cm.ID;
        }

        static void Refresh(CManagedComponentWrapper inst)
        {
            inst.AcquireConnections(null);
            inst.ReinitializeMetaData();
            inst.ReleaseConnections();
        }

        static void Connect(MainPipe mp, IDTSOutput100 from, IDTSComponentMetaData100 to)
        {
            IDTSPath100 path = mp.PathCollection.New();
            path.AttachPathAndPropagateNotifications(from, to.InputCollection[0]);
        }

        static IDTSOutput100 Output(IDTSComponentMetaData100 c, string name)
        {
            foreach (IDTSOutput100 o in c.OutputCollection) if (o.Name == name) return o;
            throw new Exception("Output not found: " + name + " on " + c.Name);
        }

        static IDTSOutput100 MainOutput(IDTSComponentMetaData100 c)
        {
            foreach (IDTSOutput100 o in c.OutputCollection) if (!o.IsErrorOut) return o;
            throw new Exception("No output on " + c.Name);
        }

        static IDTSComponentMetaData100 FlatSource(MainPipe mp, string name, ConnectionManager ff)
        {
            CManagedComponentWrapper i;
            IDTSComponentMetaData100 c = Comp(mp, "Flat File Source", name, out i);
            UseConnection(c, ff);
            i.SetComponentProperty("RetainNulls", true);
            Refresh(i);
            return c;
        }

        static IDTSComponentMetaData100 OleSource(MainPipe mp, string name, ConnectionManager cm, string sql)
        {
            CManagedComponentWrapper i;
            IDTSComponentMetaData100 c = Comp(mp, "OLE DB Source", name, out i);
            UseConnection(c, cm);
            i.SetComponentProperty("AccessMode", 2);   // SQL command
            i.SetComponentProperty("SqlCommand", sql);
            Refresh(i);
            return c;
        }

        // Derived column that only uses variables / literals.
        static IDTSComponentMetaData100 Derived(MainPipe mp, string name, IDTSOutput100 upstream, params object[] defs)
        {
            CManagedComponentWrapper i;
            IDTSComponentMetaData100 c = Comp(mp, "Derived Column", name, out i);
            Connect(mp, upstream, c);
            IDTSOutput100 o = MainOutput(c);
            // defs: name, DataType, length, expression (repeated)
            for (int k = 0; k < defs.Length; k += 4)
            {
                IDTSOutputColumn100 oc = i.InsertOutputColumnAt(o.ID, o.OutputColumnCollection.Count, (string)defs[k], "");
                oc.SetDataTypeProperties((RW.DataType)defs[k + 1], (int)defs[k + 2], 0, 0, 0);
                oc.ErrorRowDisposition = DTSRowDisposition.RD_FailComponent;
                oc.TruncationRowDisposition = DTSRowDisposition.RD_FailComponent;
                SetProp(oc.CustomPropertyCollection, "Expression", (string)defs[k + 3]);
                SetProp(oc.CustomPropertyCollection, "FriendlyExpression", (string)defs[k + 3]);
            }
            return c;
        }

        static void SetProp(IDTSCustomPropertyCollection100 props, string name, object value)
        {
            foreach (IDTSCustomProperty100 p in props)
                if (p.Name == name) { p.Value = value; return; }
            IDTSCustomProperty100 np = props.New();
            np.Name = name;
            np.Value = value;
            if (name == "Expression" || name == "FriendlyExpression")
                np.ExpressionType = DTSCustomPropertyExpressionType.CPET_NOTIFY;
        }

        static IDTSComponentMetaData100 RowCount(MainPipe mp, string name, IDTSOutput100 upstream, string variable)
        {
            CManagedComponentWrapper i;
            IDTSComponentMetaData100 c = Comp(mp, "Row Count", name, out i);
            i.SetComponentProperty("VariableName", "User::" + variable);
            Connect(mp, upstream, c);
            return c;
        }

        static IDTSComponentMetaData100 OleDest(MainPipe mp, string name, ConnectionManager cm, string table,
                                                IDTSOutput100 upstream, Dictionary<string, string> rename)
        {
            CManagedComponentWrapper i;
            IDTSComponentMetaData100 c = Comp(mp, "OLE DB Destination", name, out i);
            UseConnection(c, cm);
            i.SetComponentProperty("AccessMode", 3);   // table - fast load
            i.SetComponentProperty("OpenRowset", table);
            i.SetComponentProperty("FastLoadKeepNulls", false);   // unmapped columns get their DEFAULT (loaded_at)
            i.SetComponentProperty("FastLoadOptions", "TABLOCK,CHECK_CONSTRAINTS");
            Connect(mp, upstream, c);
            Refresh(i);
            IDTSInput100 input = c.InputCollection[0];
            IDTSVirtualInput100 vin = input.GetVirtualInput();
            HashSet<string> used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (IDTSVirtualInputColumn100 vc in vin.VirtualInputColumnCollection)
            {
                string target = (rename != null && rename.ContainsKey(vc.Name)) ? rename[vc.Name] : vc.Name;
                IDTSExternalMetadataColumn100 ext = null;
                foreach (IDTSExternalMetadataColumn100 e in input.ExternalMetadataColumnCollection)
                    if (string.Equals(e.Name, target, StringComparison.OrdinalIgnoreCase)) { ext = e; break; }
                if (ext == null || used.Contains(ext.Name)) continue;
                used.Add(ext.Name);
                IDTSInputColumn100 ic = i.SetUsageType(input.ID, vin, vc.LineageID, DTSUsageType.UT_READONLY);
                i.MapInputColumn(input.ID, ic.ID, ext.ID);
            }
            return c;
        }

        // Full-cache lookup; rows without a match go to the "Lookup No Match Output".
        static IDTSComponentMetaData100 Lookup(MainPipe mp, string name, ConnectionManager cm, string sql,
                                               IDTSOutput100 upstream, string inputCol, string refCol,
                                               string refKey, string outCol)
        {
            CManagedComponentWrapper i;
            IDTSComponentMetaData100 c = Comp(mp, "Lookup", name, out i);
            UseConnection(c, cm);
            i.SetComponentProperty("SqlCommand", sql);
            i.SetComponentProperty("CacheType", 0);        // full cache
            i.SetComponentProperty("NoMatchBehavior", 1);  // redirect rows to no match output
            Connect(mp, upstream, c);
            Refresh(i);
            IDTSInput100 input = c.InputCollection[0];
            IDTSVirtualInput100 vin = input.GetVirtualInput();
            IDTSVirtualInputColumn100 vcol = null;
            foreach (IDTSVirtualInputColumn100 vc in vin.VirtualInputColumnCollection)
                if (vc.Name == inputCol) vcol = vc;
            if (vcol == null) throw new Exception("Lookup input column not found: " + inputCol);
            IDTSInputColumn100 ic = i.SetUsageType(input.ID, vin, vcol.LineageID, DTSUsageType.UT_READONLY);
            i.SetInputColumnProperty(input.ID, ic.ID, "JoinToReferenceColumn", refCol);
            IDTSOutput100 match = Output(c, "Lookup Match Output");
            IDTSOutputColumn100 oc = i.InsertOutputColumnAt(match.ID, 0, outCol, "");
            oc.SetDataTypeProperties(RW.DataType.DT_I4, 0, 0, 0, 0);
            i.SetOutputColumnProperty(match.ID, oc.ID, "CopyFromReferenceColumn", refKey);
            return c;
        }

        // ========================================================== 01 flights
        static Package BuildFlightIngestion()
        {
            Package p = NewPackage("01_Flight_Ingestion",
                "Incremental load of the monthly BTS On-Time files into stage.stg.bts_flight (Foreach loop over files).");
            AddParentConfigs(p);
            ExprVar(p, "SourceDir", "", "@[User::RepoRoot] + \"\\\\data\\\\raw\\\\bts\"");
            p.Variables.Add("FileName", false, "User", "flights_" + Year + "_01.csv");
            ExprVar(p, "FilePath", "", "@[User::SourceDir] + \"\\\\\" + @[User::FileName]");
            p.Variables.Add("Skip", false, "User", 0);
            p.Variables.Add("RowsLoaded", false, "User", 0);
            ConnectionManager stage = OleDb(p, "stage", "stage");
            ConnectionManager dwh = OleDb(p, "dwh", "dwh");
            ConnectionManager ff = FlatFile(p, "FF BTS monthly file", BtsCols,
                Path.Combine(RepoRoot, "data\\raw\\bts\\flights_" + Year + "_01.csv"), "@[User::FilePath]");
            AddOnErrorHandler(p, dwh, "AuditId");

            ForEachLoop loop = FileLoop(p, "FEL Monthly BTS files", "@[User::SourceDir]",
                "\"flights_\" + (DT_WSTR,4)@[User::Year] + \"_*.csv\"", "FileName");
            TaskHost begin = Sql(loop, "SQL Begin file - incremental check", dwh,
                "\"EXEC etl.usp_stage_file_begin @file_name = N'\" + @[User::FileName] + \"', @source = 'BTS', " +
                "@package_name = N'Flight ingestion', @parent_id = \" + (DT_WSTR,12)@[User::MasterAuditId] + " +
                "\", @force = \" + (DT_WSTR,1)@[User::ForceReload]", "AuditId", "Skip");
            TaskHost dft;
            MainPipe mp = DataFlow(loop, "DFT Stage BTS file", out dft);
            IDTSComponentMetaData100 src = FlatSource(mp, "FF Read BTS csv", ff);
            IDTSComponentMetaData100 der = Derived(mp, "DER Add lineage", MainOutput(src),
                "source_file", RW.DataType.DT_WSTR, 260, "@[User::FileName]",
                "batch_id", RW.DataType.DT_I4, 0, "@[User::AuditId]");
            IDTSComponentMetaData100 cnt = RowCount(mp, "CNT Rows staged", MainOutput(der), "RowsLoaded");
            OleDest(mp, "DST stg.bts_flight", stage, "[stg].[bts_flight]", MainOutput(cnt), null);
            TaskHost end = Sql(loop, "SQL End file - register in file_load_log", dwh,
                "\"EXEC etl.usp_stage_file_end @audit_id = \" + (DT_WSTR,12)@[User::AuditId] + \", @file_name = N'\" + " +
                "@[User::FileName] + \"', @source = 'BTS', @rows = \" + (DT_WSTR,12)@[User::RowsLoaded]");
            Then(loop, begin, dft, "@[User::Skip] == 0");
            Then(loop, dft, end, null);
            return p;
        }

        // ========================================================== 02 weather
        static Package BuildWeather()
        {
            Package p = NewPackage("02_Weather_Ingestion",
                "Incremental load of hourly METAR files, then weather cleansing into dw.dim_weather.");
            AddParentConfigs(p);
            ExprVar(p, "SourceDir", "", "@[User::RepoRoot] + \"\\\\data\\\\raw\\\\weather\"");
            p.Variables.Add("FileName", false, "User", "metar_" + Year + "_01.csv");
            ExprVar(p, "FilePath", "", "@[User::SourceDir] + \"\\\\\" + @[User::FileName]");
            p.Variables.Add("Skip", false, "User", 0);
            p.Variables.Add("RowsLoaded", false, "User", 0);
            ConnectionManager stage = OleDb(p, "stage", "stage");
            ConnectionManager dwh = OleDb(p, "dwh", "dwh");
            ConnectionManager ff = FlatFile(p, "FF METAR monthly file", MetarCols,
                Path.Combine(RepoRoot, "data\\raw\\weather\\metar_" + Year + "_01.csv"), "@[User::FilePath]");
            AddOnErrorHandler(p, dwh, "AuditId");

            ForEachLoop loop = FileLoop(p, "FEL Monthly METAR files", "@[User::SourceDir]",
                "\"metar_\" + (DT_WSTR,4)@[User::Year] + \"_*.csv\"", "FileName");
            TaskHost begin = Sql(loop, "SQL Begin file - incremental check", dwh,
                "\"EXEC etl.usp_stage_file_begin @file_name = N'\" + @[User::FileName] + \"', @source = 'METAR', " +
                "@package_name = N'Weather', @parent_id = \" + (DT_WSTR,12)@[User::MasterAuditId] + " +
                "\", @force = \" + (DT_WSTR,1)@[User::ForceReload]", "AuditId", "Skip");
            TaskHost dft;
            MainPipe mp = DataFlow(loop, "DFT Stage METAR file", out dft);
            IDTSComponentMetaData100 src = FlatSource(mp, "FF Read METAR csv", ff);
            IDTSComponentMetaData100 der = Derived(mp, "DER Add lineage", MainOutput(src),
                "source_file", RW.DataType.DT_WSTR, 260, "@[User::FileName]",
                "batch_id", RW.DataType.DT_I4, 0, "@[User::AuditId]");
            IDTSComponentMetaData100 cnt = RowCount(mp, "CNT Rows staged", MainOutput(der), "RowsLoaded");
            OleDest(mp, "DST stg.metar", stage, "[stg].[metar]", MainOutput(cnt), null);
            TaskHost end = Sql(loop, "SQL End file - register in file_load_log", dwh,
                "\"EXEC etl.usp_stage_file_end @audit_id = \" + (DT_WSTR,12)@[User::AuditId] + \", @file_name = N'\" + " +
                "@[User::FileName] + \"', @source = 'METAR', @rows = \" + (DT_WSTR,12)@[User::RowsLoaded]");
            Then(loop, begin, dft, "@[User::Skip] == 0");
            Then(loop, dft, end, null);

            TaskHost cleanse = Sql(p, "SQL Cleanse weather into dim_weather", dwh,
                "\"EXEC etl.usp_load_weather_dim @parent_id = \" + (DT_WSTR,12)@[User::MasterAuditId]");
            Then(p, loop, cleanse, null);
            return p;
        }

        // ========================================================== 03 reference
        static Package BuildReference()
        {
            Package p = NewPackage("03_Reference_Dimensions",
                "Full reload of OpenFlights and FAA reference files, then SCD type 1 MERGE of dim_date, dim_time, dim_carrier, dim_airport and dim_aircraft.");
            AddParentConfigs(p);
            ConnectionManager stage = OleDb(p, "stage", "stage");
            ConnectionManager dwh = OleDb(p, "dwh", "dwh");
            AddOnErrorHandler(p, dwh, "MasterAuditId");

            TaskHost trunc = Sql(p, "SQL Truncate reference stage tables", dwh, "\"EXEC etl.usp_truncate_reference_stage\"");
            Sequence seq = (Sequence)p.Executables.Add("STOCK:SEQUENCE");
            seq.Name = "SEQ Stage reference files";
            object[][] files = {
                new object[] { "OpenFlights airports", "openflights\\\\airports.csv", AirportCols, "[stg].[openflights_airport]" },
                new object[] { "OpenFlights airlines", "openflights\\\\airlines.csv", AirlineCols, "[stg].[openflights_airline]" },
                new object[] { "FAA master", "faa\\\\master.csv", FaaMasterCols, "[stg].[faa_master]" },
                new object[] { "FAA aircraft models", "faa\\\\acftref.csv", FaaRefCols, "[stg].[faa_acftref]" } };
            foreach (object[] f in files)
            {
                string label = (string)f[0], rel = (string)f[1], table = (string)f[3];
                ConnectionManager ff = FlatFile(p, "FF " + label, (Col[])f[2],
                    Path.Combine(RepoRoot, "data\\raw\\" + rel.Replace("\\\\", "\\")),
                    "@[User::RepoRoot] + \"\\\\data\\\\raw\\\\" + rel + "\"");
                TaskHost dft;
                MainPipe mp = DataFlow(seq, "DFT Stage " + label, out dft);
                IDTSComponentMetaData100 src = FlatSource(mp, "FF Read " + label, ff);
                IDTSComponentMetaData100 der = Derived(mp, "DER Add lineage", MainOutput(src),
                    "source_file", RW.DataType.DT_WSTR, 260, "\"" + rel.Replace("\\\\", "/") + "\"",
                    "batch_id", RW.DataType.DT_I4, 0, "@[User::MasterAuditId]");
                OleDest(mp, "DST " + table, stage, table, MainOutput(der), null);
            }
            TaskHost dims = Sql(p, "SQL Load dimensions - SCD1 MERGE", dwh,
                "\"EXEC etl.usp_load_reference_dims @year = \" + (DT_WSTR,4)@[User::Year] + \", @hub_list = N'\" + " +
                "@[User::HubList] + \"', @parent_id = \" + (DT_WSTR,12)@[User::MasterAuditId]");
            Then(p, trunc, seq, null);
            Then(p, seq, dims, null);
            return p;
        }

        // ========================================================== 04 fact
        static Package BuildFactLoad()
        {
            Package p = NewPackage("04_Fact_Load",
                "Per BTS month: prepare flights in T-SQL (typing, local->UTC, weather matching, flags), then a data flow " +
                "resolves surrogate keys with Lookups and redirects unmatched rows to etl.etl_error_rows.");
            AddParentConfigs(p);
            ExprVar(p, "SourceDir", "", "@[User::RepoRoot] + \"\\\\data\\\\raw\\\\bts\"");
            p.Variables.Add("FileName", false, "User", "flights_" + Year + "_01.csv");
            p.Variables.Add("Skip", false, "User", 0);
            p.Variables.Add("PeriodYear", false, "User", 0);
            p.Variables.Add("PeriodMonth", false, "User", 0);
            p.Variables.Add("RowsInserted", false, "User", 0);
            ConnectionManager dwh = OleDb(p, "dwh", "dwh");
            AddOnErrorHandler(p, dwh, "AuditId");

            ForEachLoop loop = FileLoop(p, "FEL Months to load", "@[User::SourceDir]",
                "\"flights_\" + (DT_WSTR,4)@[User::Year] + \"_*.csv\"", "FileName");
            TaskHost begin = Sql(loop, "SQL Prepare month - typing, UTC, weather, flags", dwh,
                "\"EXEC etl.usp_fact_month_begin @file_name = N'\" + @[User::FileName] + \"', @parent_id = \" + " +
                "(DT_WSTR,12)@[User::MasterAuditId] + \", @force = \" + (DT_WSTR,1)@[User::ForceReload]",
                "AuditId", "Skip", "PeriodYear", "PeriodMonth");

            TaskHost dft;
            MainPipe mp = DataFlow(loop, "DFT Load fact_flight - surrogate key lookups", out dft);
            IDTSComponentMetaData100 src = OleSource(mp, "SRC etl.flight_prepared", dwh,
                "SELECT flight_id, date_key, carrier_code, flight_number, tail_number, origin_code, dest_code, " +
                "sched_dep_time_key, sched_arr_time_key, sched_dep_local, sched_dep_utc, sched_arr_utc, " +
                "dep_weather_key, arr_weather_key, delay_cause_key, dep_delay_min, arr_delay_min, taxi_out_min, " +
                "taxi_in_min, air_time_min, sched_elapsed_min, actual_elapsed_min, distance_mi, carrier_delay_min, " +
                "weather_delay_min, nas_delay_min, security_delay_min, late_aircraft_delay_min, is_dep_delayed15, " +
                "is_delayed15, is_cancelled, is_diverted, leg_of_day, sched_turn_min, batch_id, source_year, source_month, " +
                "CAST(flight_id AS nvarchar(200)) AS err_natural_key, " +
                "CAST(CONCAT(CONVERT(char(10), flight_date, 23), ' ', carrier_code, flight_number, ' ', origin_code, '-', dest_code, ' tail ', tail_number) AS nvarchar(2000)) AS err_raw_row " +
                "FROM etl.flight_prepared");
            IDTSComponentMetaData100 lkCarrier = Lookup(mp, "LKP dim_carrier", dwh,
                "SELECT carrier_key, carrier_code FROM dw.dim_carrier", MainOutput(src),
                "carrier_code", "carrier_code", "carrier_key", "carrier_key");
            IDTSComponentMetaData100 lkOrigin = Lookup(mp, "LKP dim_airport (origin)", dwh,
                "SELECT airport_key, iata_code FROM dw.dim_airport", Output(lkCarrier, "Lookup Match Output"),
                "origin_code", "iata_code", "airport_key", "origin_airport_key");
            IDTSComponentMetaData100 lkDest = Lookup(mp, "LKP dim_airport (destination)", dwh,
                "SELECT airport_key, iata_code FROM dw.dim_airport", Output(lkOrigin, "Lookup Match Output"),
                "dest_code", "iata_code", "airport_key", "dest_airport_key");
            IDTSComponentMetaData100 lkAircraft = Lookup(mp, "LKP dim_aircraft", dwh,
                "SELECT aircraft_key, tail_number FROM dw.dim_aircraft", Output(lkDest, "Lookup Match Output"),
                "tail_number", "tail_number", "aircraft_key", "aircraft_key");
            IDTSComponentMetaData100 cnt = RowCount(mp, "CNT Rows inserted", Output(lkAircraft, "Lookup Match Output"), "RowsInserted");
            Dictionary<string, string> factMap = new Dictionary<string, string>();
            factMap["flight_id"] = "flight_key";
            OleDest(mp, "DST dw.fact_flight", dwh, "[dw].[fact_flight]", MainOutput(cnt), factMap);

            // Rejected rows: one branch per lookup -> error table
            object[][] rejects = {
                new object[] { lkCarrier, "carrier", "carrier_code" },
                new object[] { lkOrigin, "origin airport", "origin_code" },
                new object[] { lkDest, "destination airport", "dest_code" },
                new object[] { lkAircraft, "aircraft", "tail_number" } };
            Dictionary<string, string> errMap = new Dictionary<string, string>();
            errMap["err_natural_key"] = "natural_key";
            errMap["err_raw_row"] = "raw_row";
            errMap["err_audit_id"] = "audit_id";
            foreach (object[] r in rejects)
            {
                IDTSComponentMetaData100 lk = (IDTSComponentMetaData100)r[0];
                string what = (string)r[1], column = (string)r[2];
                IDTSComponentMetaData100 der = Derived(mp, "DER Reject reason - " + what, Output(lk, "Lookup No Match Output"),
                    "err_audit_id", RW.DataType.DT_I4, 0, "@[User::AuditId]",
                    "source_table", RW.DataType.DT_WSTR, 128, "\"etl.flight_prepared\"",
                    "error_column", RW.DataType.DT_WSTR, 128, "\"" + column + "\"",
                    "error_reason", RW.DataType.DT_WSTR, 400, "\"Lookup failed: unknown " + what + "\"");
                OleDest(mp, "DST etl_error_rows - " + what, dwh, "[etl].[etl_error_rows]", MainOutput(der), errMap);
            }

            TaskHost end = Sql(loop, "SQL End month - audit and columnstore maintenance", dwh,
                "\"EXEC etl.usp_fact_month_end @audit_id = \" + (DT_WSTR,12)@[User::AuditId] + \", @file_name = N'\" + " +
                "@[User::FileName] + \"', @rows_inserted = \" + (DT_WSTR,12)@[User::RowsInserted]");
            Then(loop, begin, dft, "@[User::Skip] == 0");
            Then(loop, dft, end, null);
            return p;
        }

        // ========================================================== 05 aggregation + ML
        static Package BuildAggregationMl()
        {
            Package p = NewPackage("05_Aggregation_ML",
                "Refreshes the mart aggregates for newly loaded months, then calls Python to train/score the delay model and detect anomalous days.");
            AddParentConfigs(p);
            ConnectionManager mart = OleDb(p, "mart", "mart");
            ConnectionManager dwh = OleDb(p, "dwh", "dwh");
            AddOnErrorHandler(p, dwh, "MasterAuditId");
            TaskHost agg = Sql(p, "SQL Refresh mart aggregates", mart,
                "\"EXEC mart.usp_refresh_pending @parent_id = \" + (DT_WSTR,12)@[User::MasterAuditId]");
            TaskHost train = Process(p, "EPT Train and score delay model (Python)", "python\\ml\\train.py");
            train.SetExpression("Arguments", "\"python\\\\ml\\\\train.py --parent-audit-id \" + (DT_WSTR,12)@[User::MasterAuditId]");
            TaskHost anom = Process(p, "EPT Detect anomalous days (Python)", "python\\ml\\anomalies.py");
            anom.SetExpression("Arguments", "\"python\\\\ml\\\\anomalies.py --parent-audit-id \" + (DT_WSTR,12)@[User::MasterAuditId]");
            Then(p, agg, train, "@[User::RunML] == 1");
            Then(p, train, anom, null);
            return p;
        }

        // ========================================================== 00 master
        static Package BuildMaster()
        {
            Package p = NewPackage("00_Master",
                "Master package: runs the five ETL packages in order and records the run in etl.etl_audit_log. Scheduled by SQL Server Agent.");
            ConnectionManager dwh = OleDb(p, "dwh", "dwh");
            AddOnErrorHandler(p, dwh, "MasterAuditId");
            TaskHost start = Sql(p, "SQL Master audit start", dwh,
                "\"DECLARE @id int; EXEC etl.usp_audit_start N'Master', N'Master run \" + (DT_WSTR,4)@[User::Year] + " +
                "\"', NULL, @id OUTPUT; SELECT @id AS audit_id;\"", "MasterAuditId");
            Executable prev = start;
            foreach (string child in new[] { "01_Flight_Ingestion", "02_Weather_Ingestion", "03_Reference_Dimensions",
                                             "04_Fact_Load", "05_Aggregation_ML" })
            {
                ConnectionManager fcm = p.Connections.Add("FILE");
                fcm.Name = "PKG " + child;
                fcm.ConnectionString = Path.Combine(OutDir, child + ".dtsx");
                fcm.SetExpression("ConnectionString", "@[User::RepoRoot] + \"\\\\etl\\\\ssis\\\\" + child + ".dtsx\"");
                TaskHost ep = (TaskHost)p.Executables.Add("STOCK:ExecutePackageTask");
                ep.Name = "EPK " + child;
                if (ep.Properties.Contains("UseProjectReference")) ep.Properties["UseProjectReference"].SetValue(ep, false);
                ep.Properties["Connection"].SetValue(ep, fcm.Name);
                Then(p, prev, ep, null);
                prev = ep;
            }
            TaskHost end = Sql(p, "SQL Master audit end", dwh,
                "\"EXEC etl.usp_audit_end @audit_id = \" + (DT_WSTR,12)@[User::MasterAuditId] + \", @status = 'SUCCESS'\"");
            Then(p, prev, end, null);
            return p;
        }
    }
}
